#!/usr/local/bin/php
<?php

/*
 * Copyright (C) 2026 Frédéric Geoffroy
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 *
 * 1. Redistributions of source code must retain the above copyright notice,
 *    this list of conditions and the following disclaimer.
 *
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES,
 * INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY
 * AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
 * AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY,
 * OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

/*
 * Runs as root through configd and always answers with a single json object.
 * Prepares the backup (selection, name, encryption); everything related to Proton is done by the helper.
 */

require_once('script/load_phalcon.php');

use OPNsense\Backup\Local;
use OPNsense\Core\Config;
use OPNsense\Core\File;
use OPNsense\ProtonDriveBackup\ProtonDriveBackup;

const HELPER = '/usr/local/libexec/protondrive-backup/protondrive-helper';
const STATE_DIR = '/var/db/protondrive-backup';
const LOGIN_LIFETIME = 540; /* Proton drops an unused sign-in after 10 minutes */

/**
 * call the helper, request on stdin, answer on stdout, log on stderr
 */
function helper($command, $request = [])
{
    $process = proc_open(
        [HELPER, $command],
        [['pipe', 'r'], ['pipe', 'w'], ['file', STATE_DIR . '/helper.log', 'w']],
        $pipes,
        STATE_DIR,
        ['HOME' => STATE_DIR, 'PATH' => '/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/bin', 'TMPDIR' => STATE_DIR]
    );
    if (!is_resource($process)) {
        throw new Exception('Unable to start the Proton Drive helper');
    }
    fwrite($pipes[0], json_encode($request, JSON_THROW_ON_ERROR | JSON_UNESCAPED_UNICODE));
    fclose($pipes[0]);
    $output = stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    $code = proc_close($process);
    foreach (array_slice(file(STATE_DIR . '/helper.log', FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [], 0, 20) as $line) {
        syslog(LOG_WARNING, 'protondrive-backup: ' . substr($line, 0, 500));
    }
    $result = json_decode($output, true);
    if (!is_array($result)) {
        throw new Exception(sprintf('The Proton Drive helper stopped unexpectedly (exit code %d)', $code));
    } elseif ($result['status'] !== 'ok') {
        throw new Exception($result['message']);
    }
    return $result;
}

/**
 * one operation at a time: the helper renews the session tokens, a second instance would use stale ones
 */
function lock($name, $wait = true)
{
    /* close on exec, the detached sign-in must not inherit the lock */
    $handle = fopen(STATE_DIR . "/{$name}.lock", 'ce');
    if (!flock($handle, $wait ? LOCK_EX : LOCK_EX | LOCK_NB)) {
        fclose($handle);
        return null;
    }
    return $handle;
}

function read_state($name)
{
    $data = @file_get_contents(STATE_DIR . "/{$name}.json");
    return $data ? json_decode($data, true) : null;
}

function remote_target($mdl)
{
    $prefix = 'config';
    if (!$mdl->prefixhostname->isEmpty()) {
        $system = Config::getInstance()->object()->system;
        $prefix = strtolower(sprintf('%s.%s', $system->hostname, $system->domain));
    }
    return ['folder' => (string)$mdl->folder, 'prefix' => $prefix];
}

function do_backup($mdl)
{
    if (!Config::getInstance()->isValid()) {
        throw new Exception('The current configuration is not valid');
    }
    /* /conf/backup always contains the latest configuration, its timestamp identifies the version */
    $latest = null;
    foreach (glob('/conf/backup/config-*.xml') as $filename) {
        if (preg_match('/config-(\d+)(?:\.(\d+))?(?:_\d+)?\.xml$/', $filename, $match)) {
            $fraction = substr(str_pad($match[2] ?? '', 4, '0'), 0, 4);
            $key = sprintf('%012d%s', $match[1], $fraction);
            if ($latest === null || strcmp($key, $latest['key']) > 0) {
                $stamp = gmdate('Ymd-His', (int)$match[1]) . '-' . $fraction;
                $latest = ['key' => $key, 'filename' => $filename, 'stamp' => $stamp];
            }
        }
    }
    if ($latest === null) {
        throw new Exception('No local configuration backup found in /conf/backup');
    }
    $content = file_get_contents($latest['filename']);
    if (empty($content) || @simplexml_load_string($content) === false) {
        throw new Exception('Unable to read ' . $latest['filename']);
    }
    $password = $mdl->encryptionPassword();
    if ($password !== null) {
        $content = $password !== '' ? (new Local())->encrypt($content, $password) : null;
        if (empty($content)) {
            throw new Exception('The backup could not be encrypted, nothing has been sent');
        }
    }

    $request = remote_target($mdl) + [
        'keep' => (int)(string)$mdl->backupcount,
        'prune' => (string)$mdl->prune,
        'verified' => read_state('verified')['name'] ?? null,
        'file' => STATE_DIR . '/upload.tmp'
    ];
    $request['name'] = sprintf('%s-%s%s.xml', $request['prefix'], $latest['stamp'], $password !== null ? '.enc' : '');
    try {
        File::file_put_contents($request['file'], $content, 0600);
        $result = helper('backup', $request);
    } finally {
        @unlink($request['file']);
    }
    /* a run killed before this point leaves a file which the next one checks again */
    File::file_put_contents(STATE_DIR . '/verified.json', json_encode(['name' => $request['name']]), 0600);
    foreach ($result['warnings'] as $warning) {
        syslog(LOG_WARNING, 'protondrive-backup: ' . $warning);
    }
    syslog(LOG_NOTICE, sprintf(
        'protondrive-backup: %s %s, %d kept, %d removed',
        $request['name'],
        $result['uploaded'] ? 'uploaded and verified' : 'already present',
        count($result['files']),
        count($result['removed'])
    ));
    return $result;
}

function record_backup($run)
{
    $state = ['time' => time()];
    try {
        $result = $run();
        $state += ['status' => 'ok', 'uploaded' => $result['uploaded']];
        return $result;
    } catch (Throwable $e) {
        $state += ['status' => 'failed', 'message' => $e->getMessage()];
        throw $e;
    } finally {
        File::file_put_contents(STATE_DIR . '/last.json', json_encode($state), 0600);
    }
}

/**
 * stop a sign-in which is still polling; daemon(8) locks its pidfile, so -L ignores one left by a reboot,
 * whose pid may belong to another process by now
 */
function stop_login()
{
    exec('/bin/pkill -L -F ' . STATE_DIR . '/login.pid 2> /dev/null');
}

function start_login()
{
    $login = read_state('login');
    if (($login['state'] ?? '') === 'waiting' && time() - $login['started'] < LOGIN_LIFETIME) {
        return ['url' => $login['url']];
    }
    @unlink(STATE_DIR . '/login.json');
    stop_login();
    exec(sprintf(
        '/usr/bin/env HOME=%s /usr/sbin/daemon -f -p %s/login.pid %s login',
        STATE_DIR,
        STATE_DIR,
        HELPER
    ), $output, $code);
    for ($i = 0; $code === 0 && $i < 90; $i++) {
        usleep(500000);
        $login = read_state('login');
        if (($login['state'] ?? '') === 'waiting') {
            return ['url' => $login['url']];
        } elseif (($login['state'] ?? '') === 'error') {
            throw new Exception($login['error']);
        }
    }
    throw new Exception('Unable to start the sign-in, check the Internet connection of the firewall');
}

function account_status()
{
    $login = read_state('login');
    if (($login['state'] ?? '') === 'waiting' && time() - $login['started'] >= LOGIN_LIFETIME + 60) {
        $login = null;
    }
    return [
        'connected' => is_file(STATE_DIR . '/session.json'),
        'account' => read_state('account'),
        'login' => $login ? ['state' => $login['state'], 'error' => $login['error'] ?? null] : null,
        'last' => read_state('last')
    ];
}

umask(077);
if (!is_dir(STATE_DIR)) {
    mkdir(STATE_DIR, 0700, true);
}
openlog('protondrive-backup', LOG_ODELAY, LOG_USER);
$command = $argv[1] ?? '';

try {
    $mdl = new ProtonDriveBackup();
    switch ($command) {
        case 'backup':
            $lock = lock('operation');
            $result = record_backup(fn() => do_backup($mdl));
            break;
        case 'changed':
            $result = [];
            if ($mdl->enabled->isEmpty() || $mdl->onchange->isEmpty() || !is_file(STATE_DIR . '/session.json')) {
                break;
            }
            /* a waiting instance will pick up this change as well */
            $pending = lock('pending', false);
            if ($pending === null) {
                break;
            }
            sleep((int)(string)$mdl->changedelay);
            $lock = lock('operation');
            fclose($pending); /* changes from now on need another run */
            $result = record_backup(fn() => do_backup($mdl));
            break;
        case 'list':
            $lock = lock('operation');
            $result = helper('list', remote_target($mdl));
            break;
        case 'fetch':
            $lock = lock('operation');
            $target = STATE_DIR . '/download.tmp';
            try {
                helper('fetch', remote_target($mdl) + ['name' => $argv[2] ?? '', 'file' => $target]);
                $content = @file_get_contents($target);
                if (empty($content)) {
                    throw new Exception('The downloaded backup is empty');
                }
                $result = ['name' => $argv[2], 'content' => base64_encode($content)];
            } finally {
                @unlink($target);
            }
            break;
        case 'status':
            $result = account_status();
            break;
        case 'login':
            $lock = lock('login');
            $result = start_login();
            break;
        case 'logout':
            $lock = lock('operation');
            stop_login();
            $result = helper('logout');
            @unlink(STATE_DIR . '/verified.json');
            break;
        default:
            throw new Exception('Usage: protondrive.php backup|changed|list|fetch <name>|status|login|logout');
    }
    echo json_encode(['status' => 'ok'] + $result) . "\n";
} catch (Throwable $e) {
    syslog(LOG_ERR, "protondrive-backup: {$command} failed: " . $e->getMessage());
    echo json_encode(['status' => 'failed', 'message' => $e->getMessage()], JSON_INVALID_UTF8_SUBSTITUTE) . "\n";
    exit(1);
}
