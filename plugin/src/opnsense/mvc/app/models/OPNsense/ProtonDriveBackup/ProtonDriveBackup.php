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

namespace OPNsense\ProtonDriveBackup;

use OPNsense\Base\BaseModel;
use OPNsense\Base\Messages\Message;

/**
 * Class ProtonDriveBackup
 * @package OPNsense\ProtonDriveBackup
 */
class ProtonDriveBackup extends BaseModel
{
    /**
     * @inheritdoc
     */
    public function performValidation($validateFullModel = false)
    {
        $messages = parent::performValidation($validateFullModel);
        if (
            ($validateFullModel || $this->encrypt->isFieldChanged() || $this->password->isFieldChanged()) &&
            !$this->encrypt->isEmpty() && (string)$this->password->getValue() === ''
        ) {
            $messages->appendMessage(new Message(gettext('An encryption password is required.'), 'password'));
        }
        return $messages;
    }

    /**
     * @return array|null minute and hour of the daily backup, null when it is part of the nightly remote backup
     */
    public function dailySchedule()
    {
        if (!preg_match('/^(\d{1,2}):(\d{2})$/', (string)$this->backuptime, $match)) {
            return null;
        }
        return [(int)$match[2], (int)$match[1]];
    }

    /**
     * @return string|null password used to encrypt backups, null when encryption is off
     */
    public function encryptionPassword()
    {
        return $this->encrypt->isEmpty() ? null : (string)$this->password->getValue();
    }
}
