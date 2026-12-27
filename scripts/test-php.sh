#!/usr/bin/env bash
# Checks the syntax of the plugin's PHP files and runs plugin/test, on the command line and through a web server.
#   PHP=/path/to/php scripts/test-php.sh    (default: php from the PATH)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PHP="${PHP:-php}"
T="$(mktemp -d)"
trap 'kill $(jobs -p) 2> /dev/null || true; rm -rf "$T"' EXIT

while IFS= read -r -d '' file; do
    "$PHP" -n -l "$file" > "$T/lint" 2>&1 || { cat "$T/lint"; exit 1; }
done < <(find "$ROOT/plugin" -type f \( -name '*.php' -o -name '*.inc' \) -print0)
echo "PHP syntax: OK"

"$PHP" -n "$ROOT/plugin/test/schedule.php"

# Port 0: the system picks a free one, which PHP then prints.
"$PHP" -n -S 127.0.0.1:0 -t "$ROOT/plugin/test" > "$T/server" 2>&1 &
for _ in {1..50}; do
    url="$(grep -oE 'http://127\.0\.0\.1:[0-9]+' "$T/server" || true)"
    [ -n "$url" ] && break
    sleep 0.1
done
[ -n "$url" ] || { cat "$T/server"; exit 1; }
curl -fsS --max-time 10 -o "$T/web" "$url/schedule.php"
cat "$T/web"
grep -q ' checks, 0 failed$' "$T/web"
