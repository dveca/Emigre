#!/bin/zsh
set -euo pipefail

# Recopies the release EmigreDaemon binary to /usr/local/bin/EmigreDaemon,
# signs it (see signing_identity.sh), and restarts the user LaunchAgent.

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BIN_SRC="$REPO_DIR/.build/release/EmigreDaemon"
BIN_DST="/usr/local/bin/EmigreDaemon"
SERVICE="gui/$(id -u)/com.donveca.Emigre"

# Pass --build if you also want to recompile before copying
if [[ "${1:-}" == "--build" ]]; then
	echo "Building release binary..."
	swift build --package-path "$REPO_DIR" -c release --product EmigreDaemon
fi

if [[ ! -f "$BIN_SRC" ]]; then
	echo "Error: Binary not found at $BIN_SRC"
	echo "Run with --build first: $0 --build"
	exit 1
fi

echo "Copying EmigreDaemon to $BIN_DST..."
sudo install -m 755 "$BIN_SRC" "$BIN_DST"

source "$REPO_DIR/Scripts/signing_identity.sh"
echo "Signing $BIN_DST..."
if [[ "$EMIGRE_SIGN_IDENTITY" == "-" ]]; then
	sudo codesign --force --sign - --identifier "com.donveca.Emigre.daemon" "$BIN_DST"
else
	# A certificate in the login keychain is not visible to root, so sign first.
	codesign --force --sign "$EMIGRE_SIGN_IDENTITY" --identifier "com.donveca.Emigre.daemon" "$BIN_SRC"
	sudo install -m 755 "$BIN_SRC" "$BIN_DST"
fi

# The copy inside Emigre.app (used when /usr/local/bin has none) is re-signed
# the same way, so its privacy grants can be re-added after a rebuild.
EMBEDDED="/Applications/Emigre.app/Contents/Helpers/EmigreDaemon"
if [[ -f "$EMBEDDED" ]]; then
	echo "Note: $EMBEDDED also exists; ./install.sh refreshes it with the app."
fi

echo "Restarting $SERVICE..."
launchctl kickstart -k "$SERVICE"

echo "Done:"
"$BIN_DST" --version