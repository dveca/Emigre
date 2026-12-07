#!/bin/zsh
set -euo pipefail

# Recopies the release EmigreDaemon binary to /usr/local/bin/EmigreDaemon,
# ad-hoc signs it, and restarts the user LaunchAgent.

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

echo "Ad-hoc signing $BIN_DST..."
sudo codesign --force --sign - --identifier "com.donveca.Emigre.daemon" "$BIN_DST"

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