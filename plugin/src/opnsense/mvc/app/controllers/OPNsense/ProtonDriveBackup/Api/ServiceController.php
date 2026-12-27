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

namespace OPNsense\ProtonDriveBackup\Api;

use OPNsense\Base\ApiControllerBase;
use OPNsense\Core\Backend;

/**
 * Class ServiceController
 * @package OPNsense\ProtonDriveBackup
 */
class ServiceController extends ApiControllerBase
{
    /**
     * run a configd action which answers with a json object
     */
    private function call($action, $params = [], $timeout = 60)
    {
        $result = json_decode((new Backend())->configdpRun('protondrivebackup ' . $action, $params, false, $timeout), true);
        return is_array($result) ? $result : [
            'status' => 'failed', 'message' => gettext('No answer from the backup service, see the system log.')
        ];
    }

    /**
     * same as call(), for actions which change something
     */
    private function callPost($action, $params = [], $timeout = 60)
    {
        if (!$this->request->isPost()) {
            return ['status' => 'failed', 'message' => 'POST required'];
        }
        $this->throwReadOnly();
        return $this->call($action, $params, $timeout);
    }

    /**
     * account state, answered locally without contacting Proton
     */
    public function statusAction()
    {
        return $this->call('status');
    }

    public function loginAction()
    {
        return $this->callPost('login');
    }

    public function logoutAction()
    {
        return $this->callPost('logout');
    }

    public function backupAction()
    {
        return $this->callPost('backup', [], 600);
    }

    public function listAction()
    {
        return $this->call('list', [], 600);
    }

    /**
     * @param string $name remote file name
     * @return array with the base64 encoded content
     */
    public function downloadAction($name = '')
    {
        if (!preg_match('/^[A-Za-z0-9._-]{1,300}$/', $name)) {
            return ['status' => 'failed', 'message' => gettext('Invalid file name.')];
        }
        return $this->callPost('fetch', [$name], 600);
    }

    /**
     * the cron jobs depend on the settings: enabled or not, and time of the daily backup
     */
    public function reconfigureAction()
    {
        if (!$this->request->isPost()) {
            return ['status' => 'failed'];
        }
        $this->throwReadOnly();
        (new Backend())->configdRun('cron restart');
        return ['status' => 'ok'];
    }
}
