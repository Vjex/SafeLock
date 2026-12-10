#!/bin/zsh
set -euo pipefail

APP_PATH="$1"
DMG_PATH="$2"
VOLUME_NAME="${3:-Safe Lock}"
STAGING_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGING_DIR"' EXIT

cp -R "$APP_PATH" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

cat > "$STAGING_DIR/Read Me First.txt" <<TEXT
Installing $VOLUME_NAME

0. Had the older "SeatLock" app? Quit it (Option-click its menu bar icon) and move
   /Applications/SeatLock.app to the Trash first. Your settings and face carry over.
1. Drag $VOLUME_NAME onto the Applications folder in this window.
2. Eject this disk image.
3. Open Applications and double-click $VOLUME_NAME.

macOS will say the app "cannot be opened" or is from an unidentified developer.
That is expected: $VOLUME_NAME is not distributed through the App Store or notarized by Apple.
To allow it once:

  macOS 15 Sequoia and later:
    System Settings > Privacy & Security, scroll down, click "Open Anyway" next to
    $VOLUME_NAME, then confirm with your password.

  macOS 14 Sonoma:
    Right-click (or Control-click) $VOLUME_NAME in Applications, choose Open, then Open again.

Or, in Terminal:
    xattr -dr com.apple.quarantine "/Applications/$VOLUME_NAME.app"

On first launch, allow camera access when asked. $VOLUME_NAME then lives in the menu bar
next to the clock (it has no Dock icon). Right-click its icon for the menu.

Recommended: System Settings > Lock Screen > "Require password after screen saver begins
or display is turned off" = Immediately.

Requires macOS 14 Sonoma or newer and a Mac with a camera.
TEXT

rm -f "$DMG_PATH"
hdiutil create -volname "$VOLUME_NAME" -srcfolder "$STAGING_DIR" -fs HFS+ -format UDZO -ov "$DMG_PATH" >/dev/null
hdiutil verify "$DMG_PATH" >/dev/null
echo "created $DMG_PATH"
