#!/usr/bin/env python3
"""Generates a signed pkg(8) repository around a package: catalogue, signatures, and script to run on the firewall."""
import hashlib
import io
import json
import pathlib
import subprocess
import sys
import tarfile

package, key, url, out, template = (pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3].rstrip('/'),
                                    pathlib.Path(sys.argv[4]), pathlib.Path(sys.argv[5]))


def openssl(*args, data=None):
    return subprocess.run(['openssl', *args], input=data, stdout=subprocess.PIPE, check=True).stdout


public = openssl('pkey', '-in', key, '-pubout')


def archive(name, member, data):
    """"<member>", its signature and the public key. pkg signs the SHA-256 digest written in hexadecimal."""
    signature = openssl('dgst', '-sha256', '-sign', key, '-binary', data=hashlib.sha256(data).hexdigest().encode())
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode='w', format=tarfile.USTAR_FORMAT) as tar:
        for part, content in ((f'{member}.sig', signature), (f'{member}.pub', public), (member, data)):
            info = tarfile.TarInfo(part)
            info.size, info.mode, info.uname, info.gname = len(content), 0o644, 'root', 'wheel'
            tar.addfile(info, io.BytesIO(content))
    subprocess.run(['zstd', '-q', '-f', '-19', '-o', out / name], input=raw.getvalue(), check=True)


content = package.read_bytes()
with subprocess.Popen(['zstd', '-dcq', package], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as zstd:
    with tarfile.open(fileobj=zstd.stdout, mode='r|') as tar:
        first = tar.next()
        assert first.name == '+COMPACT_MANIFEST', first.name
        manifest = json.load(tar.extractfile(first))
    zstd.kill()  # the header is enough: no need to decompress the rest
manifest |= {'sum': hashlib.sha256(content).hexdigest(), 'path': package.name, 'repopath': package.name,
             'pkgsize': len(content)}

(out / package.name).write_bytes(content)
compact = json.dumps(manifest, separators=(',', ':'), ensure_ascii=False)
archive('packagesite.pkg', 'packagesite.yaml', (compact + '\n').encode())
archive('data.pkg', 'data', ('{"groups":[],"expired_packages":[],"packages":[' + compact + ']}').encode())
(out / 'meta.conf').write_text('''version = 2;
packing_format = "tzst";
manifests = "packagesite.yaml";
data = "data";
filesite = "filesite.yaml";
manifests_archive = "packagesite";
filesite_archive = "filesite";
''')
fingerprint = hashlib.sha256(public).hexdigest()
(out / 'depot.sh').write_text(template.read_text().replace('@URL@', url).replace('@FINGERPRINT@', fingerprint))
print(f'{out}: {manifest["name"]} {manifest["version"]}\nKey fingerprint: {fingerprint}\nURL: {url}')
