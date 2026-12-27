#!/usr/bin/env bash
# Compares the published Proton SDK with the one bundled in the plugin: README (rules, new encryption), license and
# JavaScript versions. Reports nothing if nothing changed.
#   scripts/watch-sdk.sh          prints the report
#   scripts/watch-sdk.sh issue    opens or updates an issue in the GitHub repository (see .github/workflows)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/versions.sh"
LABEL=sdk-watch
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

pids=()
for file in README.md LICENSE.md client/js/CHANGELOG.md; do
    for ref in "$SDK_COMMIT" HEAD; do
        curl -fsSL --retry 3 --max-time 30 --create-dirs -o "$T/$ref/$file" \
            "https://raw.githubusercontent.com/ProtonDriveApps/sdk/$ref/$file" & pids+=($!)
    done
done
for pid in "${pids[@]}"; do wait "$pid"; done

# Text written by others: always in a code block, where neither mentions nor formatting take effect.
block() { echo "~~~~~~${1:-}"; head -c 25000 | sed 's/~~~~~~/~~~/g'; printf '\n~~~~~~\n\n'; }
changes() { diff -U2 --label bundled --label published "$T/$SDK_COMMIT/$1" "$T/HEAD/$1" || [ $? = 1 ]; }

title="Proton SDK: new version"
for file in README.md LICENSE.md; do
    changes "$file" > "$T/diff"
    [ -s "$T/diff" ] || continue
    title="Proton SDK: rules or announcements changed"
    { printf '## %s changed\n\nRead this first: rules for third-party applications, new encryption.\n\n' "$file"
      block diff < "$T/diff"; } >> "$T/body"
done
changes client/js/CHANGELOG.md | sed -n '1,2d; s/^+//p' > "$T/diff"
if [ -s "$T/diff" ]; then
    { printf '## New JavaScript versions\n\n'; block < "$T/diff"; } >> "$T/body"
fi
[ -s "$T/body" ] || { echo "Proton SDK: nothing new since ${SDK_COMMIT:0:8}" >&2; exit 0; }

mark="<!-- $LABEL:$(sha256sum < "$T/body" | cut -d' ' -f1) -->"
{ echo "The plugin bundles commit [\`${SDK_COMMIT:0:8}\`](https://github.com/ProtonDriveApps/sdk/compare/$SDK_COMMIT...HEAD)."
  printf 'To change version: `SDK_COMMIT` in `scripts/versions.sh`.\n\n'
  cat "$T/body"; echo "$mark"; } > "$T/report"
[ "${1:-}" = issue ] || { echo "# $title"; echo; cat "$T/report"; exit 0; }

# Only one open issue at a time, and no reminder for changes already reported, even if the issue is closed.
# Only the owner can set a label: an issue written by someone else is never mistaken for ours.
gh label create "$LABEL" --force --description "Proton SDK changes" > /dev/null
gh issue list --label "$LABEL" --state all --limit 200 --json number,state,body > "$T/issues"
if jq -e --arg mark "$mark" 'any(.[]; .body | contains($mark))' "$T/issues" > /dev/null; then
    echo "Already reported"
    exit 0
fi
open="$(jq -r 'map(select(.state == "OPEN")) | first | .number // empty' "$T/issues")"
if [ -n "$open" ]; then
    gh issue edit "$open" --title "$title" --body-file "$T/report"
    gh issue comment "$open" --body "New changes: the issue has been updated."
else
    gh issue create --title "$title" --body-file "$T/report" --label "$LABEL" \
        ${GITHUB_REPOSITORY_OWNER:+--assignee "$GITHUB_REPOSITORY_OWNER"}
fi
