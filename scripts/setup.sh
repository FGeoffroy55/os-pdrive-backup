#!/usr/bin/env bash
# Prepares the build: downloads Bun and the official Proton SDK, at the versions set in versions.sh.
# PROTON_SDK=<folder> uses an SDK that is already prepared instead.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/versions.sh"

mkdir -p "$ROOT/vendor" "$BUN_DIR"
cd "$BUN_DIR"
base="https://github.com/oven-sh/bun/releases/download/bun-v$BUN_VERSION"
for name in "$BUN_HOST" "$BUN_TARGET"; do
    [ -x "$name/bun" ] && continue
    [ -f "$name.zip" ] || curl -sfL --retry 3 -O "$base/$name.zip"
    grep " $name.zip\$" <<< "$BUN_SHA256" | sha256sum -c -
    python3 -I -m zipfile -e "$name.zip" .
    chmod +x "$name/bun"
done
export PATH="$BUN_DIR/$BUN_HOST:$PATH"

# The SDK's bun.lock files point to an internal Proton mirror, unreachable from outside: use the public registry
# during installation. The integrity hashes in the file are still verified.
install() (
    cd "$1"
    cp bun.lock bun.lock.orig
    trap 'mv -f bun.lock.orig bun.lock' EXIT
    sed -i 's|https://pkg.protontech.ch/npm/npm-public/|https://registry.npmjs.org/|g' bun.lock
    bun install --frozen-lockfile
)
SDK="${PROTON_SDK:-$(dirname "$BUN_DIR")/sdk-$SDK_COMMIT}"
if [ -z "${PROTON_SDK:-}" ] && [ ! -d "$SDK" ]; then
    rm -rf "$SDK.tmp"
    git clone -q --filter=blob:none --no-checkout https://github.com/ProtonDriveApps/sdk.git "$SDK.tmp"
    git -C "$SDK.tmp" checkout -q "$SDK_COMMIT"
    install "$SDK.tmp/client/js"
    (cd "$SDK.tmp/client/js" && bun run build)
    install "$SDK.tmp/incubating/account/js"
    install "$SDK.tmp/cli"
    mv "$SDK.tmp" "$SDK"
fi
[ -d "$SDK/cli/node_modules" ] || { echo "Proton SDK not found or not prepared: $SDK" >&2; exit 1; }
ln -sfn "$(cd "$SDK" && pwd)" "$ROOT/vendor/sdk"
ln -sfn ../vendor/sdk/cli/node_modules "$ROOT/helper/node_modules"
echo "Ready: SDK $SDK, Bun $BUN_VERSION"
