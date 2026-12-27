#!/usr/bin/env bash
# Tries the signed repository and depot.sh with a real pkg(8), built for Linux from github.com/freebsd/pkg:
#   PKG=/path/to/pkg scripts/test-depot.sh
# Dummy package, throwaway key, local server and temporary roots: nothing else is touched.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PKG="${PKG:?path to the pkg program expected}"
T="$(mktemp -d)"
trap 'kill $(jobs -p) 2> /dev/null || true; rm -rf "$T"' EXIT
mkdir -p "$T"/{bin,srv/{ok,other},pkg}

for version in 1.0 2.0; do
    mkdir -p "$T/stage/usr/local/share/sample"
    echo "$version" > "$T/stage/usr/local/share/sample/version"
    python3 -I "$ROOT/scripts/mkpkg.py" "$T/stage" "$ROOT/plugin" "$version" "$T/pkg" js@sample > /dev/null
done
NEW="$T/pkg/os-pdrive-backup-2.0.pkg"
for site in ok other; do
    openssl genpkey -quiet -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$T/$site.key"
    python3 -I "$ROOT/scripts/mkrepo.py" "$NEW" "$T/$site.key" @SITE@ "$T/srv/$site" "$ROOT/scripts/depot.sh.in" > /dev/null
done
cp -r "$T/srv/ok" "$T/srv/package"
printf X | dd of="$T/srv/package/${NEW##*/}" bs=1 seek=300 conv=notrunc 2> /dev/null
cp -r "$T/srv/ok" "$T/srv/catalogue"
cat > "$T/server.py" <<'P'
import functools, http.server, io, pathlib, subprocess, sys, tarfile
root = pathlib.Path(sys.argv[1])
# Catalogue modified while keeping the original signature.
for name, member in (('data.pkg', 'data'), ('packagesite.pkg', 'packagesite.yaml')):
    path, out = root / 'catalogue' / name, io.BytesIO()
    plain = subprocess.run(['zstd', '-dcq', path], stdout=subprocess.PIPE, check=True).stdout
    with tarfile.open(fileobj=io.BytesIO(plain)) as old, tarfile.open(fileobj=out, mode='w') as new:
        for info in old:
            data = old.extractfile(info).read()
            if info.name == member:
                data = data.replace(b'"version":"2.0"', b'"version":"9.0"')
            info.size = len(data)
            new.addfile(info, io.BytesIO(data))
    subprocess.run(['zstd', '-qf', '-o', path], input=out.getvalue(), check=True)
class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if '/latest/' not in self.path:
            return super().do_GET()
        self.send_response(302)  # like GitHub releases
        self.send_header('Location', self.path.replace('/latest/', '/'))
        self.end_headers()
    def log_message(self, *args):
        pass
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(Handler, directory=root))
(root.parent / 'port.tmp').write_text(str(server.server_port))
(root.parent / 'port.tmp').rename(root.parent / 'port')
server.serve_forever()
P
python3 -I "$T/server.py" "$T/srv" &
for _ in {1..50}; do [ -f "$T/port" ] && break; sleep 0.1; done
URL="http://127.0.0.1:$(cat "$T/port")"

cat > "$T/bin/pkg" <<'P'
#!/bin/sh
export INSTALL_AS_USER=yes ASSUME_ALWAYS_YES=yes
exec "$PKG" -o ABI=FreeBSD:15:amd64 -o OSVERSION=1500000 -o PKG_DBDIR="$CASE/db" -o PKG_CACHEDIR="$CASE/cache" \
    -o REPOS_DIR="$CASE/etc/repos" -r "$CASE/root" "$@"
P
chmod +x "$T/bin/pkg"
export PATH="$T/bin:$PATH"

# check <name> <url> <expected version> <repository added: yes|no> [script]
check() {
    export CASE="$T/case-$1" PKG_ETC="$T/case-$1/etc"
    mkdir -p "$CASE"/{db,cache,etc} "$CASE/root$CASE"
    ln -s "$CASE/etc" "$CASE/root$CASE/etc"  # pkg looks for fingerprints under its root
    sed "s#@SITE@#$2#" "$T/srv/${5:-ok}/depot.sh" > "$CASE/depot.sh"
    pkg add "$T/pkg/os-pdrive-backup-1.0.pkg" > "$CASE/log" 2>&1
    timeout 40 sh "$CASE/depot.sh" >> "$CASE/log" 2>&1 || true
    local got declared=no
    got="$(pkg query %v os-pdrive-backup)"
    [ -e "$CASE/etc/repos/PDriveBackup.conf" ] && declared=yes
    if [ "$got $declared" != "$3 $4" ]; then
        echo "FAILED $1: version $got, added $declared (expected: $3, $4)"
        cat "$CASE/log"
        return 1
    fi
    if [ "$4" = yes ]; then
        [ "$(pkg query %R os-pdrive-backup)" = PDriveBackup ] || { echo "FAILED $1: package not attached to the repository"; return 1; }
        sh "$CASE/depot.sh" remove > /dev/null
        [ -z "$(find "$CASE/etc" -type f)" ] || { echo "FAILED $1: repository not fully removed"; return 1; }
    fi
    echo "OK    $1"
}
pids=()
check update "$URL/latest/ok" 2.0 yes & pids+=($!)
check tampered-catalogue "$URL/catalogue" 1.0 no & pids+=($!)
check tampered-package "$URL/package" 1.0 no & pids+=($!)
check wrong-key "$URL/ok" 1.0 no other & pids+=($!)
check unreachable http://127.0.0.1:9 1.0 no & pids+=($!)
status=0
for pid in "${pids[@]}"; do wait "$pid" || status=1; done
exit $status
