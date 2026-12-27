#!/usr/bin/env bash
# Publishes the current version, already tagged and prepared by repo.sh: sources, then signed package.
#   scripts/publish.sh notes.md
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NOTES="$(realpath "${1:?notes file expected}")"
cd "$ROOT"
VERSION="$(cat VERSION)"
[ -z "$(git status --porcelain)" ] && [ "$(git rev-parse HEAD)" = "$(git rev-parse "v$VERSION^{commit}")" ] || {
    echo "Commit your changes and tag v$VERSION first" >&2; exit 1; }
[ -f "dist/repo/os-pdrive-backup-$VERSION.pkg" ] || { echo "Run scripts/repo.sh first" >&2; exit 1; }

# The GPL license of a bundled library requires the sources to accompany the package.
git push --atomic origin HEAD:main "v$VERSION"
gh release create "v$VERSION" -R FGeoffroy55/os-pdrive-backup --verify-tag --latest \
    --title "os-pdrive-backup $VERSION" --notes-file "$NOTES" dist/repo/*
echo "GitHub may take a minute or two to serve the new version."
