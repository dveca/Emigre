#!/bin/bash
# Builds dist/Emigre.dmg: a clean release build, Emigre.app with the Finder
# extension and EmigreDaemon inside, an Applications link and a short README.
#	Scripts/build_dmg.sh
# Set EMIGRE_SIGN_IDENTITY to a certificate name or hash; ad-hoc (-) by default.
set -euo pipefail

SRC_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$SRC_DIR/dist"
WORK="$SRC_DIR/.build/dmg-stage"
DMG="$DIST/Emigre.dmg"

echo "Building release..."
swift build -c release --package-path "$SRC_DIR"
BIN_DIR="$(swift build -c release --package-path "$SRC_DIR" --show-bin-path)"

echo "Assembling Emigre.app..."
rm -rf "$WORK"
"$SRC_DIR/Scripts/stage_app.sh" "$BIN_DIR" "$WORK/app"

CONTENT="$WORK/content"
mkdir -p "$CONTENT"
ditto "$WORK/app/Emigre.app" "$CONTENT/Emigre.app"
ln -s /Applications "$CONTENT/Applications"
cat > "$CONTENT/README.txt" <<'TXT'
Emigre setup (3 steps)

1. Drag Emigre.app onto the Applications folder in this window.
2. Open Emigre from Applications. It starts its background service,
   EmigreDaemon, by itself. If macOS says the app is from an unidentified
   developer, right-click Emigre.app, choose Open, then Open again.
3. In System Settings > Privacy & Security, turn on EmigreDaemon in BOTH:
   - Device Control and Data Access (called Accessibility on macOS 26 and earlier)
   - Input Monitoring
   If it is not listed, click +, press Cmd+Shift+G and enter:
   /Applications/Emigre.app/Contents/Helpers/EmigreDaemon
   Then click Restart in Emigre.

The Finder menu appears when you right-click empty space in a Finder window.
Turn on the Finder extension in System Settings > General > Login Items &
Extensions if Emigre asks.
TXT

mkdir -p "$DIST"
rm -f "$DMG"
hdiutil create -volname "Emigre" -srcfolder "$CONTENT" -ov -format UDZO "$DMG"
rm -rf "$WORK"
echo "Built $DMG ($(du -h "$DMG" | cut -f1))"
