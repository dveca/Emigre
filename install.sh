#!/bin/bash
# Build, install and control DVDaemon.
#	./install.sh			build and install everything (asks for sudo once)
#	./install.sh --enable		start the agent and the Finder extension
#	./install.sh --disable		stop both (stays off across restarts)
#	./install.sh --uninstall	remove everything (config goes to the Trash)
set -euo pipefail

LABEL="com.dveca.dvdaemon"
BIN="/usr/local/bin/dvdaemon"
DOMAIN="gui/$(id -u)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
OLD_LABEL="com.donveca.winzoom"
OLD_PLIST="$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_DIR="$HOME/.config/dvdaemon"
# The single app: Control Center + host of the Finder extension.
APP="/Applications/DVDaemon.app"
APPEX="$APP/Contents/PlugIns/DVDaemonFinderSync.appex"
APP_ID="com.dveca.DVDaemon"
EXT_ID="$APP_ID.FinderSync"
# The host app before 1.1, replaced by DVDaemon.app.
OLD_APP="/Applications/DVDaemonFinder.app"
OLD_APPEX="$OLD_APP/Contents/PlugIns/DVDaemonFinderSync.appex"
OLD_EXT_ID="com.dveca.DVDaemonFinder.FinderSync"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
# Ad-hoc by default. Set DVD_SIGN_IDENTITY to a certificate name or hash from
# "security find-identity -v -p codesigning" to keep permissions across rebuilds.
SIGN_IDENTITY="${DVD_SIGN_IDENTITY:--}"

die() { echo "error: $*" >&2; exit 1; }

# bootout can finish asynchronously, so wait until the service is gone.
stop_agent() {
	launchctl print "$DOMAIN/$1" >/dev/null 2>&1 || return 0
	launchctl bootout "$DOMAIN/$1" 2>/dev/null || true
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		launchctl print "$DOMAIN/$1" >/dev/null 2>&1 || return 0
		sleep 1
	done
	die "could not stop $1"
}

start_agent() {
	launchctl enable "$DOMAIN/$LABEL"
	for _ in 1 2 3 4 5; do
		launchctl bootstrap "$DOMAIN" "$PLIST" && return 0
		sleep 1
	done
	die "launchctl bootstrap failed for $PLIST"
}

build() {
	swift build -c release --package-path "$SRC_DIR"
	BIN_DIR="$(swift build -c release --package-path "$SRC_DIR" --show-bin-path)"
	BUILT="$BIN_DIR/dvdaemon"
}

# Assembles and signs DVDaemon.app and its extension, inside first. The staging
# folder is under .build so that it is not indexed or registered.
stage_app() {
	STAGE="$SRC_DIR/.build/app-stage"
	local app="$STAGE/DVDaemon.app"
	local appex="$app/Contents/PlugIns/DVDaemonFinderSync.appex"
	rm -rf "$STAGE"
	mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$appex/Contents/MacOS"
	cp "$SRC_DIR/Bundles/DVDaemonApp/Info.plist" "$app/Contents/Info.plist"
	# The binary is DVDaemonApp in the build folder (see Package.swift).
	cp "$BIN_DIR/DVDaemonApp" "$app/Contents/MacOS/DVDaemon"
	"$BIN_DIR/MakeIcon" "$STAGE/AppIcon.iconset"
	iconutil -c icns "$STAGE/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
	rm -rf "$STAGE/AppIcon.iconset"
	cp "$SRC_DIR/Bundles/DVDaemonFinderSync/Info.plist" "$appex/Contents/Info.plist"
	cp "$BIN_DIR/DVDaemonFinderSync" "$appex/Contents/MacOS/"
	codesign --force --sign "$SIGN_IDENTITY" \
		--entitlements "$SRC_DIR/Bundles/DVDaemonFinderSync/FinderSync.entitlements" "$appex"
	codesign --force --sign "$SIGN_IDENTITY" --identifier "$APP_ID" "$app"
	codesign --verify --strict "$app"
}

# Asks a running DVDaemon.app to quit (it may ask to save), then makes sure.
quit_app() {
	pgrep -f "$APP/Contents/MacOS/DVDaemon" >/dev/null 2>&1 || return 0
	osascript -e "with timeout of 15 seconds" -e "tell application id \"$APP_ID\" to quit" \
		-e "end timeout" >/dev/null 2>&1 || true
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		pgrep -f "$APP/Contents/MacOS/DVDaemon" >/dev/null 2>&1 || return 0
		sleep 1
	done
	pkill -f "$APP/Contents/MacOS/DVDaemon" || true
}

# Removes /Applications/DVDaemonFinder.app (1.0) and its extension registration.
remove_legacy_app() {
	pluginkit -e ignore -i "$OLD_EXT_ID" >/dev/null 2>&1 || true
	[ ! -d "$OLD_APPEX" ] || pluginkit -r "$OLD_APPEX" || true
	if [ -d "$OLD_APP" ]; then
		"$LSREGISTER" -u "$OLD_APP" >/dev/null 2>&1 || true
		rm -rf "$OLD_APP"
		echo "Removed the old $OLD_APP."
	fi
}

install_app() {
	[ ! -d "$APPEX" ] || pluginkit -r "$APPEX" || true
	rm -rf "$APP"
	ditto "$STAGE/DVDaemon.app" "$APP"
	rm -rf "$STAGE"
	# Every running copy (old and new hosts), so no old build keeps serving the menu.
	pkill -x DVDaemonFinderSync || true
	"$LSREGISTER" -f -R -trusted "$APP"
	pluginkit -a "$APPEX" || echo "warning: could not register the Finder extension" >&2
	pluginkit -e use -i "$EXT_ID" || true
}

extension_enabled() {
	for _ in 1 2 3 4 5; do
		pluginkit -m -i "$EXT_ID" | grep -q '^+' && return 0
		sleep 1
	done
	return 1
}

full_install() {
	build
	stage_app
	# sudo first: if it fails, whatever is running now stays running.
	sudo mkdir -p /usr/local/bin
	quit_app
	stop_agent "$LABEL"
	sudo install -m 755 -o root -g wheel "$BUILT" "$BIN"
	# An ad-hoc signature changes on every rebuild, so permissions must be re-added.
	# A certificate in the login keychain is not visible to root, so sign a copy.
	if [ "$SIGN_IDENTITY" = "-" ]; then
		sudo codesign --force --sign - --identifier "$LABEL" "$BIN"
	else
		codesign --force --sign "$SIGN_IDENTITY" --identifier "$LABEL" "$BUILT"
		sudo install -m 755 -o root -g wheel "$BUILT" "$BIN"
	fi
	# Never overwrites an existing config.json or templates.
	"$BIN" --init-config
	"$BIN" --check-config || echo "warning: fix the config; defaults are used until then" >&2
	# Remove the old WinZoom agent (its source folder and config are kept).
	stop_agent "$OLD_LABEL"
	rm -f "$OLD_PLIST"
	mkdir -p "$HOME/Library/LaunchAgents"
	install -m 644 "$SRC_DIR/LaunchAgent/$LABEL.plist" "$PLIST"
	start_agent
	# After the agent is running, so a failure here does not leave it stopped.
	remove_legacy_app
	install_app
	if extension_enabled; then
		echo "Finder extension registered and enabled."
	else
		echo "warning: enable DVDaemon in System Settings > General > Login Items & Extensions" >&2
	fi
	cat <<NEXT

Installed and started. Finish setup:
	1. Open /Applications/DVDaemon.app. Its Status pane shows what is missing.
	2. System Settings > Privacy & Security > Device Control and Data Access
		(called Accessibility before macOS 27)
	3. System Settings > Privacy & Security > Input Monitoring
	Enable dvdaemon in BOTH (remove an old dvdaemon entry first). If it is not
	listed, click "+", press Cmd+Shift+G and enter $BIN
	4. Click Restart in DVDaemon.app (or: launchctl kickstart -k $DOMAIN/$LABEL)
Finder menu: right-click empty space in a Finder window.
Logs: /tmp/dvdaemon.err.log
Config: $CONFIG_DIR/config.json
NEXT
}

# Mirrors Uninstall... in DVDaemon.app.
uninstall() {
	quit_app
	stop_agent "$LABEL"
	# Clears a "disabled" override, so a later install starts normally.
	launchctl enable "$DOMAIN/$LABEL" 2>/dev/null || true
	rm -f "$PLIST"
	pluginkit -e ignore -i "$EXT_ID" >/dev/null 2>&1 || true
	[ ! -d "$APPEX" ] || pluginkit -r "$APPEX" || true
	pkill -x DVDaemonFinderSync || true
	remove_legacy_app
	local stamp
	stamp="$(date +%Y-%m-%d-%H%M%S)"
	if [ -d "$CONFIG_DIR" ]; then
		mv "$CONFIG_DIR" "$HOME/.Trash/dvdaemon-config-$stamp"
		echo "Moved $CONFIG_DIR to the Trash."
	fi
	if [ -d "$APP" ]; then
		"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
		mv "$APP" "$HOME/.Trash/DVDaemon-$stamp.app"
		echo "Moved $APP to the Trash."
	fi
	if [ -e "$BIN" ]; then
		sudo rm -f "$BIN"
		echo "Removed $BIN."
	fi
	echo "Uninstalled. Remove dvdaemon from Device Control and Data Access and Input Monitoring in System Settings."
}

[ "$(id -u)" -ne 0 ] || die "run without sudo; the script asks for it when needed"

case "${1:-}" in
	"") full_install ;;
	--enable)
		[ -x "$BIN" ] && [ -f "$PLIST" ] || die "not installed; run ./install.sh first"
		stop_agent "$LABEL"
		start_agent
		pluginkit -e use -i "$EXT_ID" || true
		;;
	--disable)
		launchctl disable "$DOMAIN/$LABEL"
		stop_agent "$LABEL"
		# Without the agent the menu items could not do anything.
		pluginkit -e ignore -i "$EXT_ID" || true
		;;
	--uninstall) uninstall ;;
	*) echo "Usage: ./install.sh [--enable|--disable|--uninstall]" >&2; exit 2 ;;
esac
