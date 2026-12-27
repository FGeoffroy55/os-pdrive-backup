#!/usr/bin/env python3
"""Assembles a FreeBSD pkg(8) package from a folder: JSON manifest then files, tar + zstd."""
import hashlib
import io
import json
import pathlib
import subprocess
import sys
import tarfile
import time

stage, plugin, version, dist = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3], pathlib.Path(sys.argv[4])
sdk = sys.argv[5].removeprefix('js@')
NAME = 'pdrive-backup'
PKGNAME = f'os-{NAME}'
COMMENT = 'Back up the configuration to Proton Drive (unofficial)'
MAINTAINER = 'N/A'
WWW = 'https://github.com/FGeoffroy55/os-pdrive-backup'

marker = stage / f'usr/local/opnsense/version/{NAME}'
marker.parent.mkdir(parents=True, exist_ok=True)
marker.write_text(json.dumps({
    'product_abi': '', 'product_arch': 'amd64', 'product_conflicts': '', 'product_email': MAINTAINER,
    'product_hash': '', 'product_id': PKGNAME, 'product_name': NAME, 'product_tier': '4',
    'product_version': version, 'product_website': WWW,
}, indent=4) + '\n')

paths = sorted(p for p in stage.rglob('*') if p.is_file())
modes = {p: 0o755 if p.stat().st_mode & 0o100 else 0o644 for p in paths}
target = lambda p: '/' + str(p.relative_to(stage))

# Same actions as the OPNsense package templates (plugins/Templates).
CONFIGURE = 'if [ -f /usr/local/etc/rc.configure_plugins ]; then /usr/local/etc/rc.configure_plugins %s; fi\n'
CONFIGD = 'if [ -f /usr/local/etc/rc.d/configd ]; then /usr/local/etc/rc.d/configd restart; fi\n'
# Unlike the web interface, "pkg add" does not register the plugin in config.xml: without this, it shows up
# as "misconfigured". A "remove" has no effect if the plugin is still on disk (update).
REGISTER = ('if [ -f /usr/local/opnsense/scripts/firmware/register.php ]; then '
            f'/usr/local/opnsense/scripts/firmware/register.php %s {PKGNAME}; fi\n')
# Without this, a reinstall loses its daily job and an uninstall leaves it behind.
CRON = ('if [ -f /conf/config.xml ] && [ -x /usr/local/sbin/pluginctl ]; then '
        '/usr/local/sbin/pluginctl -s cron restart; fi\n')
scripts = {
    'post-install': REGISTER % 'install' + CONFIGD
    + 'if [ -f /usr/local/opnsense/mvc/script/run_migrations.php ]; then '
      '/usr/local/opnsense/mvc/script/run_migrations.php OPNsense/ProtonDriveBackup; fi\n'
    + CONFIGURE % 'POST_INSTALL' + CRON,
    'post-deinstall': REGISTER % 'remove' + CONFIGURE % 'POST_DEINSTALL' + CRON,
}
manifest = {
    'name': PKGNAME, 'origin': f'opnsense/{PKGNAME}', 'version': version, 'comment': COMMENT,
    'maintainer': MAINTAINER, 'www': WWW, 'abi': 'FreeBSD:*:amd64', 'arch': 'freebsd:*:x86:64',
    'prefix': '/usr/local', 'flatsize': sum(p.stat().st_size for p in paths),
    'licenselogic': 'and', 'licenses': ['BSD2CLAUSE', 'BSD3CLAUSE', 'GPLv3', 'LGPL20', 'LGPL3+', 'MIT'],
    # Shown by the "Info" button in System > Firmware > Plugins.
    'desc': (plugin / 'pkg-descr').read_text().strip() + f'\n\nProton Drive SDK version: {sdk}', 'categories': ['sysutils'],
}
full = manifest | {
    'files': {target(p): '1$' + hashlib.sha256(p.read_bytes()).hexdigest() for p in paths},
    'scripts': scripts,
}

output = dist / f'{PKGNAME}-{version}.pkg'
raw = output.with_suffix('.tar')
# Build date: OPNsense's PHP and Volt caches rely on it to detect an update.
built = int(time.time())
with tarfile.open(raw, 'w', format=tarfile.PAX_FORMAT) as tar:
    def add(name, data, mode):
        info = tarfile.TarInfo(name)
        info.size, info.mode, info.mtime = len(data), mode, built
        info.uname, info.gname = 'root', 'wheel'
        tar.addfile(info, io.BytesIO(data))
    add('+COMPACT_MANIFEST', json.dumps(manifest | {'scripts': scripts}).encode(), 0o644)
    add('+MANIFEST', json.dumps(full).encode(), 0o644)
    for p in paths:
        add(target(p), p.read_bytes(), modes[p])
subprocess.run(['zstd', '-q', '-f', '-T0', '-9', '--rm', raw, '-o', output], check=True)
print(f'{output} ({output.stat().st_size / 1e6:.1f} MB)')
