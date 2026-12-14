#!/bin/bash
# Assembles Emigre.app (with the Finder extension and EmigreDaemon inside) and
# signs it inside out: the helper binary, the extension, then the app.
#	Scripts/stage_app.sh BIN_DIR STAGE_DIR
# BIN_DIR is the release build folder; STAGE_DIR receives Emigre.app. Signs as
# Scripts/signing_identity.sh decides.
# Used by install.sh and build_dmg.sh so both ship the same bundle.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 BIN_DIR STAGE_DIR" >&2; exit 2; }
BIN_DIR="$1"
STAGE="$2"
SRC_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC_DIR/Scripts/signing_identity.sh"
SIGN_IDENTITY="$EMIGRE_SIGN_IDENTITY"
APP_ID="com.donveca.Emigre"
APP="$STAGE/Emigre.app"
APPEX="$APP/Contents/PlugIns/EmigreFinderExtension.appex"

rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources" "$APPEX/Contents/MacOS"
cp "$SRC_DIR/Bundles/EmigreApp/Info.plist" "$APP/Contents/Info.plist"
# The binary is EmigreApp in the build folder (see Package.swift).
cp "$BIN_DIR/EmigreApp" "$APP/Contents/MacOS/Emigre"
# The daemon travels inside the app, so dragging the app to /Applications is
# enough. The app writes the LaunchAgent that points here (no sudo).
cp "$BIN_DIR/EmigreDaemon" "$APP/Contents/Helpers/EmigreDaemon"
"$BIN_DIR/MakeIcon" "$STAGE/AppIcon.iconset"
iconutil -c icns "$STAGE/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$STAGE/AppIcon.iconset"
cp "$SRC_DIR/Bundles/EmigreFinderExtension/Info.plist" "$APPEX/Contents/Info.plist"
cp "$BIN_DIR/EmigreFinderExtension" "$APPEX/Contents/MacOS/"

codesign --force --sign "$SIGN_IDENTITY" --identifier "$APP_ID.daemon" "$APP/Contents/Helpers/EmigreDaemon"
codesign --force --sign "$SIGN_IDENTITY" \
	--entitlements "$SRC_DIR/Bundles/EmigreFinderExtension/FinderSync.entitlements" "$APPEX"
codesign --force --sign "$SIGN_IDENTITY" --identifier "$APP_ID" "$APP"
codesign --verify --strict "$APP"
