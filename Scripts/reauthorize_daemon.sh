#!/bin/zsh
set -euo pipefail

# Recopies the release dvdaemon binary to /usr/local/bin/dvdaemon,
# ad-hoc signs it, and restarts the user LaunchAgent.

REPO_DIR="$HOME/Code/DVDaemon"
BIN_SRC="$REPO_DIR/.build/release/dvdaemon"
BIN_DST="/usr/local/bin/dvdaemon"
SERVICE="gui/$(id -u)/com.dveca.dvdaemon"

# Pass --build if you also want to recompile before copying
if [[ "${1:-}" == "--build" ]]; then
	echo "Building release binary..."
	swift build --package-path "$REPO_DIR" -c release --product dvdaemon
fi

if [[ ! -f "$BIN_SRC" ]]; then
	echo "Error: Binary not found at $BIN_SRC"
	echo "Run with --build first: $0 --build"
	exit 1
fi

echo "Copying dvdaemon to $BIN_DST..."
sudo install -m 755 "$BIN_SRC" "$BIN_DST"

echo "Ad-hoc signing $BIN_DST..."
sudo codesign --force --sign - "$BIN_DST"

echo "Restarting $SERVICE..."
launchctl kickstart -k "$SERVICE"

echo "Done:"
"$BIN_DST" --version