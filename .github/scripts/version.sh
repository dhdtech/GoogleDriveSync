#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

LATEST_TAG=$(git tag --list 'v[0-9]*' | sort -V | tail -1)

if [ -n "$LATEST_TAG" ]; then
  BASE="${LATEST_TAG#v}"
else
  BASE=$(grep -m1 'MARKETING_VERSION = ' GoogleDriveSync.xcodeproj/project.pbxproj \
    | sed 's/.*= //; s/;//')
fi

MAJOR="${BASE%%.*}"
REST="${BASE#*.}"
MINOR="${REST%%.*}"
PATCH="${REST#*.}"

VERSION="$MAJOR.$MINOR.$((PATCH + 1))"
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
  VERSION="$MAJOR.$MINOR.$((PATCH + 2))"
fi

echo "$VERSION $(date +%s)"
