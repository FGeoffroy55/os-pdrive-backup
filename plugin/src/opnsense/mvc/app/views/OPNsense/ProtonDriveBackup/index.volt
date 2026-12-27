{#
Copyright (C) 2026 Frédéric Geoffroy
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice,
   this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES,
INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY
AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY,
OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.
#}

<script>
    $(document).ready(function () {
        const api = '/api/protondrivebackup/service/';
        let loginTimer = null;
        let connected = null;

        function notify(type, text) {
            BootstrapDialog.show({
                type: type,
                title: "{{ lang._('Proton Drive (unofficial)') }}",
                message: $('<div/>').text(text),
                buttons: [{label: "{{ lang._('Close') }}", action: (dialog) => dialog.close()}]
            });
        }

        /* the API escapes html in its answers; values are only ever inserted as text here */
        function decode(value) {
            if (typeof value === 'string') {
                return htmlDecode(value);
            } else if (value !== null && typeof value === 'object') {
                for (const key of Object.keys(value)) {
                    value[key] = decode(value[key]);
                }
            }
            return value;
        }

        /* every endpoint answers {status: ok|failed, message: ...} */
        function call(endpoint, button, onSuccess) {
            const icon = button ? button.find('i') : $();
            const iconClass = icon.attr('class');
            if (button) {
                button.prop('disabled', true);
                icon.attr('class', 'fa fa-spinner fa-pulse fa-fw');
            }
            ajaxCall(api + endpoint, {}, function (raw, status) {
                const data = status === 'success' ? decode(raw) : null;
                if (button) {
                    button.prop('disabled', false);
                    icon.attr('class', iconClass);
                }
                if (status === 'success' && data && data.status === 'ok') {
                    onSuccess(data);
                } else {
                    notify(BootstrapDialog.TYPE_DANGER, (data && data.message) || "{{ lang._('The request failed, see the system log.') }}");
                }
                refreshStatus();
            });
        }

        function when(seconds) {
            return new Date(seconds * 1000).toLocaleString();
        }

        function refreshStatus() {
            clearTimeout(loginTimer);
            ajaxGet(api + 'status', {}, function (data, status) {
                data = status === 'success' ? decode(data) : null;
                if (!data || data.status !== 'ok') {
                    $('#account-state').text((data && data.message) || "{{ lang._('Unknown') }}");
                    return;
                }
                const login = data.login ? data.login.state : null;
                let text = "{{ lang._('Not connected') }}";
                if (data.connected) {
                    text = "{{ lang._('Connected') }}";
                    if (data.account && data.account.email) {
                        text += ' (' + data.account.email + ')';
                    }
                }
                $('#account-state').text(text).toggleClass('text-success', data.connected).toggleClass('text-danger', !data.connected);
                $('#not-connected').toggle(!data.connected);
                $('#act-login').toggle(!data.connected);
                $('#act-logout').toggle(data.connected);
                $('#act-backup, #act-list').prop('disabled', !data.connected);

                if (!data.last) {
                    $('#last-state').text("{{ lang._('None yet') }}");
                } else if (data.last.status === 'ok') {
                    $('#last-state').text(when(data.last.time) + ' - ' + (data.last.uploaded ?
                        "{{ lang._('uploaded and verified') }}" : "{{ lang._('no change since the previous backup') }}"));
                } else {
                    $('#last-state').text(when(data.last.time) + ' - ' + "{{ lang._('failed') }}" + ': ' + data.last.message);
                }

                if (login === 'waiting') {
                    loginTimer = setTimeout(refreshStatus, 3000);
                } else {
                    $('#login-box').hide();
                    if (login === 'error' && !data.connected) {
                        $('#account-state').append(document.createTextNode(' - ' + data.login.error));
                    }
                }
                if (data.connected && connected === false) {
                    listBackups();
                }
                connected = data.connected;
            });
        }

        function showBackups(files) {
            const body = $('#backup-list').empty();
            for (const file of files) {
                const button = $('<button type="button" class="btn btn-default btn-xs"/>')
                    .append($('<i class="fa fa-download fa-fw"/>'))
                    .attr('title', "{{ lang._('Download') }}")
                    .click(function () {
                        call('download/' + encodeURIComponent(file.name), $(this), function (data) {
                            const bytes = Uint8Array.from(atob(data.content), (c) => c.charCodeAt(0));
                            const url = URL.createObjectURL(new Blob([bytes], {type: 'application/octet-stream'}));
                            const link = $('<a/>').attr({href: url, download: data.name}).appendTo('body');
                            link[0].click();
                            link.remove();
                            setTimeout(() => URL.revokeObjectURL(url), 10000);
                        });
                    });
                body.append($('<tr/>').append(
                    $('<td/>').text(file.name),
                    $('<td/>').text(new Date(file.created).toLocaleString()),
                    $('<td/>').text(file.size === null ? '' : Math.ceil(file.size / 1024) + ' KiB'),
                    $('<td/>').append(button)
                ));
            }
            if (!files.length) {
                body.append($('<tr/>').append($('<td colspan="4"/>').text("{{ lang._('No backups found in this folder.') }}")));
            }
        }

        function listBackups() {
            call('list', $('#act-list'), (data) => showBackups(data.files));
        }

        $('#act-login').click(function () {
            call('login', $(this), function (data) {
                /* only ever link to Proton itself */
                if (!data.url.startsWith('https://account.proton.me/')) {
                    notify(BootstrapDialog.TYPE_DANGER, "{{ lang._('Unexpected sign-in address.') }}");
                    return;
                }
                $('#login-link').attr('href', data.url);
                $('#login-box').show();
            });
        });
        $('#act-logout').click(function () {
            const button = $(this);
            stdDialogConfirm(
                "{{ lang._('Proton Drive (unofficial)') }}",
                "{{ lang._('Sign out? Backups will stop until you sign in again.') }}",
                "{{ lang._('Sign out') }}", "{{ lang._('Cancel') }}",
                () => call('logout', button, () => $('#backup-list').empty())
            );
        });
        $('#act-backup').click(function () {
            call('backup', $(this), function (data) {
                showBackups(data.files);
                notify(BootstrapDialog.TYPE_SUCCESS, data.uploaded ?
                    "{{ lang._('The configuration has been uploaded and verified.') }}" :
                    "{{ lang._('The current configuration is already on Proton Drive.') }}");
            });
        });
        $('#act-list').click(listBackups);

        $('#act-save').SimpleActionButton({
            onPreAction: function () {
                const deferred = new $.Deferred();
                saveFormToEndpoint('/api/protondrivebackup/settings/set', 'frm_settings', function () {
                    $('[id="protondrivebackup.password"], [id="protondrivebackup.passwordconfirm"]').val('');
                    deferred.resolve();
                }, true, () => deferred.reject());
                return deferred.promise();
            }
        });

        mapDataToFormUI({'frm_settings': '/api/protondrivebackup/settings/get'}).done(function () {
            formatTokenizersUI();
            $('.selectpicker').selectpicker('refresh');
        });
        refreshStatus();
    });
</script>

<div id="not-connected" class="alert alert-info" style="display: none;">
    {{ lang._('No Proton account is connected yet: use "Sign in" below.') }}
</div>

<ul class="nav nav-tabs" role="tablist">
    <li class="active"><a data-toggle="tab" href="#tab-backups">{{ lang._('Account and backups') }}</a></li>
    <li><a data-toggle="tab" href="#tab-settings">{{ lang._('Settings') }}</a></li>
</ul>

<div class="content-box tab-content">
    <div id="tab-backups" class="tab-pane fade in active">
        <table class="table table-condensed">
            <tbody>
                <tr><td style="width: 25%;">{{ lang._('Proton account') }}</td><td id="account-state"></td></tr>
                <tr><td>{{ lang._('Last backup') }}</td><td id="last-state"></td></tr>
            </tbody>
        </table>
        <div id="login-box" class="col-md-12" style="display: none;">
            <div class="alert alert-warning">
                <p>{{ lang._('Open the Proton sign-in page and approve the connection. It is valid for 10 minutes and this page updates by itself.') }}</p>
                <p><a id="login-link" class="btn btn-primary" target="_blank" rel="noopener noreferrer"><i class="fa fa-external-link fa-fw"></i> {{ lang._('Open the Proton sign-in page') }}</a></p>
            </div>
        </div>
        <div class="col-md-12">
            <button id="act-login" class="btn btn-primary" type="button" style="display: none;"><i class="fa fa-sign-in fa-fw"></i> {{ lang._('Sign in') }}</button>
            <button id="act-backup" class="btn btn-primary" type="button" disabled="disabled"><i class="fa fa-cloud-upload fa-fw"></i> {{ lang._('Back up now') }}</button>
            <button id="act-list" class="btn btn-default" type="button" disabled="disabled"><i class="fa fa-refresh fa-fw"></i> {{ lang._('List backups') }}</button>
            <button id="act-logout" class="btn btn-default" type="button" style="display: none;"><i class="fa fa-sign-out fa-fw"></i> {{ lang._('Sign out') }}</button>
            <p><small>{{ lang._('This is a third-party application not officially supported by Proton. Your Proton password is only entered on the Proton website, never on this firewall.') }}</small></p>
        </div>
        <table class="table table-striped table-condensed">
            <thead>
                <tr>
                    <th>{{ lang._('File') }}</th><th>{{ lang._('Sent') }}</th><th>{{ lang._('Size') }}</th><th></th>
                </tr>
            </thead>
            <tbody id="backup-list"></tbody>
        </table>
        <div class="col-md-12">
            <p><small>{{ lang._('To restore, download a file and upload it in System: Configuration: Backups. Times in file names are in UTC.') }}</small></p>
        </div>
    </div>
    <div id="tab-settings" class="tab-pane fade">
        {{ partial('layout_partials/base_form', ['fields': settingsForm, 'id': 'frm_settings']) }}
        <div class="col-md-12">
            <hr/>
            <button class="btn btn-primary" id="act-save" type="button"
                data-endpoint="/api/protondrivebackup/service/reconfigure"
                data-label="{{ lang._('Save') }}"
                data-error-title="{{ lang._('Error saving the settings') }}">
            </button>
            <br/><br/>
        </div>
    </div>
</div>
