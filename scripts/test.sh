#!/usr/bin/env bash
# Engine tests (in-memory fake Drive) and type checking, in parallel, then plugin tests if PHP is available.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/versions.sh"
BUN="$BUN_DIR/$BUN_HOST/bun"
cd "$ROOT/helper"
"$BUN" node_modules/typescript/bin/tsc --noEmit -p . & types=$!
"$BUN" test
wait "$types"
echo "Types: OK"
if command -v "${PHP:-php}" > /dev/null; then
    "$ROOT/scripts/test-php.sh"
else
    echo "PHP: not found, plugin tests skipped (see scripts/test-php.sh)"
fi
