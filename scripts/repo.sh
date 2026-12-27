#!/usr/bin/env bash
# Builds dist/repo/, a signed pkg repository containing the current version, to be published as is at the given URL.
#   scripts/repo.sh https://example.org/pkg
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/versions.sh"
URL="${1:?public URL of the repository expected}"
PACKAGE="$ROOT/dist/os-pdrive-backup-$(cat "$ROOT/VERSION").pkg"
# Outside the git repository; keep a backup. Never recreated here: signed with another key, the repository would be
# rejected by the firewalls, whose Firmware page would then fail, OPNsense updates included.
KEY="${REPO_KEY:-${XDG_CONFIG_HOME:-$HOME/.config}/os-pdrive-backup/depot.key}"
[ -f "$PACKAGE" ] || { echo "Run scripts/build.sh first" >&2; exit 1; }

[ -f "$KEY" ] || { echo "Signing key missing: put your copy back in $KEY" >&2; exit 1; }
if [ "$(openssl pkey -in "$KEY" -pubout | sha256sum | cut -d' ' -f1)" != "$REPO_FINGERPRINT" ]; then
    echo "$KEY is not the key known to the firewalls (REPO_FINGERPRINT in scripts/versions.sh)" >&2
    exit 1
fi
rm -rf "$ROOT/dist/repo"
mkdir -p "$ROOT/dist/repo"
python3 -I "$ROOT/scripts/mkrepo.py" "$PACKAGE" "$KEY" "$URL" "$ROOT/dist/repo" "$ROOT/scripts/depot.sh.in"
