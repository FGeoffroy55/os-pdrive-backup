#!/usr/bin/env bash
# Builds dist/os-pdrive-backup-<version>.pkg (FreeBSD package) from Linux.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/versions.sh"
VERSION="$(cat "$ROOT/VERSION")"
SDK="$ROOT/vendor/sdk"
STAGE="$ROOT/build/stage"
HOST_BUN="$BUN_DIR/$BUN_HOST/bun"
[ -x "$HOST_BUN" ] && [ -d "$SDK" ] || { echo "Run scripts/setup.sh first" >&2; exit 1; }

PACKAGE="$ROOT/dist/os-pdrive-backup-$VERSION.pkg"
if [ -e "$PACKAGE" ] && git -C "$ROOT" rev-parse -q --verify "refs/tags/v$VERSION" > /dev/null; then
    echo "Version $VERSION is already tagged: change VERSION, or delete $PACKAGE to rebuild it." >&2
    exit 1
fi
if [ "$(git -C "$SDK" rev-parse HEAD)" != "$SDK_COMMIT" ] || [ -n "$(git -C "$SDK" status --porcelain)" ]; then
    echo "The SDK is not at commit $SDK_COMMIT, or it has been modified: see SDK_COMMIT in scripts/versions.sh" >&2
    exit 1
fi

# Same rule as the official CLI: latest version in the changelog + commit.
sdk_version="js@$(sed -n 's/^## js\/v\([^ ]*\).*/\1/p;T;q' "$SDK/client/js/CHANGELOG.md")+$(git -C "$SDK" rev-parse HEAD | cut -c1-8)"

rm -rf "$ROOT/build"
mkdir -p "$STAGE/usr/local/libexec/protondrive-backup" "$STAGE/usr/local/share/licenses/os-pdrive-backup" "$ROOT/dist"
cp -R "$ROOT/plugin/src/." "$STAGE/usr/local/"
LICENSES="$STAGE/usr/local/share/licenses/os-pdrive-backup"
cp "$ROOT/LICENSE" "$LICENSES/LICENSE"
cp "$SDK/LICENSE.md" "$LICENSES/LICENSE.proton-sdk"
cp "$ROOT/licenses/bun.md" "$LICENSES/LICENSE.bun"

cd "$ROOT/helper"
"$HOST_BUN" build --compile --minify --target=bun-freebsd-x64-baseline \
    --compile-executable-path="$BUN_DIR/$BUN_TARGET/bun" \
    --define "APP_VERSION=\"external-drive-opnsense_backup@$VERSION-alpha\"" \
    --define "SDK_VERSION=\"$sdk_version\"" \
    --metafile="$ROOT/build/meta.json" \
    src/main.ts --outfile="$STAGE/usr/local/libexec/protondrive-backup/protondrive-helper"

python3 -I "$ROOT/scripts/licenses.py" "$ROOT/build/meta.json" "$ROOT" "$LICENSES"
python3 -I "$ROOT/scripts/mkpkg.py" "$STAGE" "$ROOT/plugin" "$VERSION" "$ROOT/dist" "$sdk_version"
