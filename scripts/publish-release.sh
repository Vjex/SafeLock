#!/bin/zsh
set -euo pipefail

REPOSITORY="Vjex/SeatLock"
VERSION="$(tr -d '[:space:]' < VERSION)"
RELEASE_NOTES="${1:-Safe Lock $VERSION}"
DMG="build/SafeLock-$VERSION.dmg"
ALWAYS_LATEST_DMG="build/SafeLock.dmg"
MANIFEST="build/update.json"

if [[ -z "${MINIMUM_VERSION:-}" ]]; then
  MINIMUM_VERSION="$(curl -fsSL "https://github.com/$REPOSITORY/releases/latest/download/update.json" 2>/dev/null \
    | /usr/bin/python3 -c 'import json, sys; print(json.load(sys.stdin)["minimumVersion"])' 2>/dev/null || echo "0.0.0")"
fi

if [[ -n "$(git status --porcelain)" ]]; then
  echo "error: commit your changes first, the release tag points at the pushed branch" >&2
  exit 1
fi
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
git fetch -q origin "$BRANCH"
if [[ "$(git rev-parse HEAD)" != "$(git rev-parse "origin/$BRANCH")" ]]; then
  echo "error: push $BRANCH first" >&2
  exit 1
fi

make dmg VERSION="$VERSION"
cp "$DMG" "$ALWAYS_LATEST_DMG"
/usr/bin/python3 - "$VERSION" "$MINIMUM_VERSION" "$REPOSITORY" "$RELEASE_NOTES" > "$MANIFEST" <<'PYTHON'
import json, sys
version, minimum, repository, notes = sys.argv[1:5]
print(json.dumps({
    "latestVersion": version,
    "minimumVersion": minimum,
    "downloadURL": f"https://github.com/{repository}/releases/download/v{version}/SafeLock-{version}.dmg",
    "releaseNotes": notes,
}, indent=2))
PYTHON

gh release create "v$VERSION" "$DMG" "$ALWAYS_LATEST_DMG" "$MANIFEST" --repo "$REPOSITORY" --target "$BRANCH" \
  --title "Safe Lock $VERSION" --notes "$RELEASE_NOTES" --latest
echo "published v$VERSION (minimum $MINIMUM_VERSION): https://github.com/$REPOSITORY/releases/tag/v$VERSION"
echo "always-latest download: https://github.com/$REPOSITORY/releases/latest/download/SafeLock.dmg"
