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

namespace OPNsense\Backup;

use OPNsense\Core\Backend;
use OPNsense\Core\Config;
use OPNsense\ProtonDriveBackup\ProtonDriveBackup;

/**
 * Class ProtonDrive backup, hooks into the nightly remote backup and the backups page
 * @package OPNsense\Backup
 */
class ProtonDrive extends Base implements IBackupProvider
{
    /**
     * @inheritdoc
     */
    public function getConfigurationFields()
    {
        return [
            [
                'name' => 'enabled',
                'type' => 'checkbox',
                'label' => gettext('Enable'),
                'help' => gettext(
                    'The Proton account and all other options are managed in System: Configuration: Proton Drive (unofficial).'
                ),
                'value' => (string)(new ProtonDriveBackup())->enabled
            ]
        ];
    }

    /**
     * @inheritdoc
     */
    public function getName()
    {
        return gettext('Proton Drive (unofficial)');
    }

    /**
     * @inheritdoc
     */
    public function setConfiguration($conf)
    {
        $mdl = new ProtonDriveBackup();
        $this->setModelProperties($mdl, ['enabled' => $conf['enabled'] ?? null]);
        $messages = $this->validateModel($mdl);
        if (empty($messages)) {
            $mdl->serializeToConfig();
            Config::getInstance()->save();
        }
        return $messages;
    }

    /**
     * @inheritdoc
     */
    public function backup()
    {
        $result = json_decode((new Backend())->configdRun('protondrivebackup backup', false, 600), true);
        if (!is_array($result) || ($result['status'] ?? '') !== 'ok') {
            throw new \Exception('Proton Drive: ' . ($result['message'] ?? gettext('no answer from the backup service')));
        }
        return array_column($result['files'], 'name');
    }

    /**
     * With a time of its own, the backup leaves the nightly remote backup: both the cron job and its script
     * run on the command line, while the backups page has to see the actual state to run its test.
     * @inheritdoc
     */
    public function isEnabled()
    {
        $mdl = new ProtonDriveBackup();
        return !$mdl->enabled->isEmpty() && (PHP_SAPI !== 'cli' || $mdl->dailySchedule() === null);
    }
}
