# os-pdrive-backup

[![Tests](https://github.com/FGeoffroy55/os-pdrive-backup/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/FGeoffroy55/os-pdrive-backup/actions/workflows/test.yml)

OPNsense plugin that backs up the firewall configuration to **Proton Drive**, using the
[official Proton SDK](https://github.com/ProtonDriveApps/sdk).

> Third-party application, unofficial and not supported by Proton. Proton only opens its service to third-party
> applications for **personal, non-commercial** use: see [Proton SDK](#proton-sdk).

## Features

- **Sign-in on the Proton website**, from any browser: the password and the 2FA code never go through the firewall.
- Backs up **every day**, at night or at a time of your choice, **on demand**, **after each change** (optional), or
  on any **Cron** schedule.
- **Read back after upload**: the file is downloaded again and compared before any cleanup.
- A configuration that has already been sent is not sent again.
- Backups can be listed and downloaded from the web interface.

## Installation

For OPNsense amd64 (26.7, FreeBSD 15). As root on the firewall:

```sh
fetch https://github.com/FGeoffroy55/os-pdrive-backup/releases/latest/download/depot.sh
grep fingerprint: depot.sh    # da291a172a1d2445c746c351859bfed6b34d74df27e3f7d34bedee61423f7343
sh depot.sh                   # adds the signed repository and installs the plugin
```

Reload the web interface, then go to **System → Configuration → Proton Drive (unofficial)**:

1. **Sign in**, then "Open the Proton sign-in page": sign in and approve;
2. **Settings** tab: adjust the settings, tick **Enable**, **Save**;
3. **Back up now** to check.

To update: **System → Firmware**; settings and sign-in are kept. Without adding the repository: download the package,
then run `pkg add -f ./os-pdrive-backup-<version>.pkg`.

To uninstall: **Sign out** on the page, then `pkg delete os-pdrive-backup`. The settings stay in `config.xml` and
the local state in `/var/db/protondrive-backup/`; delete them by hand if you want to.

## Settings

| Setting | Default | Purpose |
| --- | --- | --- |
| Enable | no | Back up every day |
| Backup time | empty | Time of the backup, for example `03:30`; empty = between 1 and 2 AM, with the other OPNsense remote backups |
| Folder | `OPNsense` | Folder in "My files"; subfolders allowed, created if needed |
| Use host name in file names | yes | Names files after the machine; keep it on if several firewalls share the folder |
| Backup count | 5 | Number of backups to keep; 0 = all |
| Old backups | trash | Proton trash, or permanent deletion |
| Back up on change | no | Also back up after a configuration change |
| Delay after a change | 60 s | Groups a series of changes (advanced mode) |
| Encrypt with a password | no | OPNsense's OpenSSL encryption, on top of Proton's |

Additional schedules: **System → Settings → Cron**, command "Proton Drive configuration backup".

Files are named `<machine>-YYYYMMDD-HHMMSS-ffff[.enc].xml` (UTC). The plugin **only** lists and deletes files of this
form that carry its prefix.

## Restoring

Download the file from the plugin page or from drive.proton.me, then go to **System → Configuration → Backups →
Restore**. For an `.enc.xml` file, tick decryption and enter the password. **Without this password the backup is
lost**: keep it somewhere other than on the firewall.

## Security

- The Proton session is stored in `/var/db/protondrive-backup/` (root only), never in `config.xml` and therefore never
  in the backups. It gives access to the Drive: revoke it in the Proton account settings (sessions) if the firewall is
  compromised or handed over. "Sign out" only erases the local copy.
- The encryption password is stored in clear text in `config.xml`, like those of other plugins.
- Restrict the page to administrators: it allows the whole configuration to be downloaded.

## Troubleshooting

Log: **System → Log Files → General**, filter on `protondrive-backup`. As root:

```sh
/usr/local/opnsense/scripts/protondrivebackup/protondrive.php status   # or backup, list
```

## Building

On Linux x86_64, with `git`, `curl`, `openssl`, `zstd` and Python 3. For a given version, the resulting executable is
identical to the one in the published package.

```sh
scripts/setup.sh    # downloads Bun and the Proton SDK, verified, to ~/.cache/os-pdrive-backup
scripts/test.sh     # engine tests, type checking, and plugin tests if PHP is available
scripts/build.sh    # dist/os-pdrive-backup-<version>.pkg
PKG=/path/to/pkg scripts/test-depot.sh    # optional: signed repository, with a pkg built for Linux
```

| Folder | Contents |
| --- | --- |
| `helper/` | TypeScript engine, compiled into a FreeBSD executable with Bun |
| `plugin/` | OPNsense side: page, API, model, configd, trigger; tests in `plugin/test/` |
| `scripts/` | Setup, tests, packaging |
| `licenses/` | Licenses that the bundled libraries do not provide themselves |

The Bun and SDK versions are pinned in `scripts/versions.sh`. The executable bundles libraries under the MIT, BSD, LGPL
and GPL-3.0 (`@protontech/crypto`) licenses; their texts are included in the package. This project's own code is under
the BSD license (`LICENSE`).

## Proton SDK

The SDK is under the MIT license, © 2025-2026 Proton AG; its text is included in the package (`LICENSE.proton-sdk`).
Access to the Proton Drive service is also subject to
[Proton's guidelines for personal projects](https://github.com/ProtonDriveApps/sdk#usage-guidelines-for-personal-projects):

- **Personal, non-commercial use**: Proton does not consider the SDK ready for third-party production use yet.
- **Identification**: the plugin identifies itself as `external-drive-opnsense_backup@<version>-alpha`. A modified
  version that is redistributed must use another name (`APP_VERSION` in `scripts/build.sh`).
- **Proton servers only**, with no intermediary, and no periodic polling of the Drive: avoid Cron jobs that run very
  often, which Proton may rate-limit.
- **No Proton logo**. "Proton" and "Proton Drive" are trademarks of Proton AG, used here to refer to the service.

**Coming up**: Proton has announced a new encryption model for the end of 2026 or early 2027, incompatible with current
versions of the SDK. Backups will then stop until the plugin is updated.
Every day, `scripts/watch-sdk.sh` compares the published SDK with the plugin's; an issue is opened here if it changed.

## Signed pkg repository

It is published in the [releases](https://github.com/FGeoffroy55/os-pdrive-backup/releases).
`sh depot.sh remove` removes it from the firewall; the plugin stays installed.

To publish a version, after changing `VERSION`:

```sh
scripts/test.sh && scripts/build.sh
scripts/repo.sh https://github.com/FGeoffroy55/os-pdrive-backup/releases/latest/download
git commit -a && git tag "v$(cat VERSION)"
scripts/publish.sh notes.md    # pushes the sources, then publishes the signed package
```

- **Signing key**: `~/.config/os-pdrive-backup/depot.key`, outside git. Keep a safe copy and never publish it:
  whoever holds it can get a package installed as root. `repo.sh` refuses any key other than the one known to the
  firewalls (`REPO_FINGERPRINT` in `scripts/versions.sh`).
- **Availability**: OPNsense suspends all its updates if a configured repository does not respond. In case of a lasting
  outage, remove the repository.
