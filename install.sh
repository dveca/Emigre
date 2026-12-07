#!/bin/bash
# Build, install and control Emigre.
#	./install.sh			build and install everything (asks for sudo once)
#	./install.sh --enable		start the agent and the Finder extension
#	./install.sh --disable		stop both (stays off across restarts)
#	./install.sh --uninstall	remove everything (config goes to the Trash)
set -euo pipefail

LABEL="com.donveca.Emigre"
BIN="/usr/local/bin/EmigreDaemon"
DOMAIN="gui/$(id -u)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
OLD_LABEL="com.donveca.winzoom"
OLD_PLIST="$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_DIR="$HOME/.config/emigre"
# The single app: Control Center + host of the Finder extension.
APP="/Applications/Emigre.app"
APPEX="$APP/Contents/PlugIns/EmigreFinderExtension.appex"
APP_ID="com.donveca.Emigre"
EXT_ID="$APP_ID.FinderExtension"
# The host app before 1.1, replaced by Emigre.app.
OLD_APP="/Applications/DVDaemonFinder.app"
OLD_APPEX="$OLD_APP/Contents/PlugIns/DVDaemonFinderSync.appex"
OLD_EXT_ID="com.dveca.DVDaemonFinder.FinderSync"
# DVDaemon 1.2 and earlier (renamed to Emigre).
DVD_LABEL="com.dveca.dvdaemon"
DVD_PLIST="$HOME/Library/LaunchAgents/$DVD_LABEL.plist"
DVD_BIN="/usr/local/bin/dvdaemon"
# The daemon binary before it was renamed to EmigreDaemon.
OLD_BIN="/usr/local/bin/emigred"
DVD_APP="/Applications/DVDaemon.app"
DVD_EXT_ID="com.dveca.DVDaemon.FinderSync"
DVD_CONFIG_DIR="$HOME/.config/dvdaemon"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
# Ad-hoc by default. Set EMIGRE_SIGN_IDENTITY to a certificate name or hash from
# "security find-identity -v -p codesigning" to keep permissions across rebuilds.
SIGN_IDENTITY="${EMIGRE_SIGN_IDENTITY:--}"

# Prints an error and exits.
# Arguments:
#	$*  the message
# Returns: never; exits with status 1.
die() { echo "error: $*" >&2; exit 1; }

# Stops a LaunchAgent and waits until launchd has dropped it, because
# bootout can finish asynchronously and a later bootstrap would fail.
# Arguments:
#	$1  the launchd label to stop
# Returns: 0 once stopped (or not loaded); exits via die after 10 s.
stop_agent() {
	launchctl print "$DOMAIN/$1" >/dev/null 2>&1 || return 0
	launchctl bootout "$DOMAIN/$1" 2>/dev/null || true
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		launchctl print "$DOMAIN/$1" >/dev/null 2>&1 || return 0
		sleep 1
	done
	die "could not stop $1"
}

# Enables and bootstraps the Emigre LaunchAgent, retrying because launchd
# may still be tearing down the previous instance.
# Arguments: none (uses $LABEL, $DOMAIN and $PLIST)
# Returns: 0 once loaded; exits via die after 5 tries.
start_agent() {
	launchctl enable "$DOMAIN/$LABEL"
	for _ in 1 2 3 4 5; do
		launchctl bootstrap "$DOMAIN" "$PLIST" && return 0
		sleep 1
	done
	die "launchctl bootstrap failed for $PLIST"
}

# Builds the release products and records where they are.
# Arguments: none
# Sets: BIN_DIR (build folder) and BUILT (the daemon binary).
build() {
	swift build -c release --package-path "$SRC_DIR"
	BIN_DIR="$(swift build -c release --package-path "$SRC_DIR" --show-bin-path)"
	BUILT="$BIN_DIR/EmigreDaemon"
}

# Assembles and signs Emigre.app, its extension and the embedded daemon under
# .build, so it is not indexed or registered before it is installed.
# Arguments: none (needs BIN_DIR from build)
# Sets: STAGE (the staging folder).
stage_app() {
	STAGE="$SRC_DIR/.build/app-stage"
	"$SRC_DIR/Scripts/stage_app.sh" "$BIN_DIR" "$STAGE"
}

# Asks a running Emigre.app to quit (it may ask to save), then makes sure.
# Arguments: none
# Returns: 0 when the app is no longer running.
quit_app() {
	pgrep -f "$APP/Contents/MacOS/Emigre" >/dev/null 2>&1 || return 0
	osascript -e "with timeout of 15 seconds" -e "tell application id \"$APP_ID\" to quit" \
		-e "end timeout" >/dev/null 2>&1 || true
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		pgrep -f "$APP/Contents/MacOS/Emigre" >/dev/null 2>&1 || return 0
		sleep 1
	done
	pkill -f "$APP/Contents/MacOS/Emigre" || true
}

# Removes the DVDaemon 1.2 install: agent, binary, app and extension. The
# config folder is moved to the new name when there is no new one yet.
# Arguments: none
remove_dvdaemon() {
	stop_agent "$DVD_LABEL"
	launchctl enable "$DOMAIN/$DVD_LABEL" 2>/dev/null || true
	rm -f "$DVD_PLIST"
	pluginkit -e ignore -i "$DVD_EXT_ID" >/dev/null 2>&1 || true
	[ ! -d "$DVD_APP/Contents/PlugIns/DVDaemonFinderSync.appex" ] ||
		pluginkit -r "$DVD_APP/Contents/PlugIns/DVDaemonFinderSync.appex" || true
	pkill -x DVDaemonFinderSync || true
	pkill -f "$DVD_APP/Contents/MacOS/DVDaemon" || true
	if [ -d "$DVD_APP" ]; then
		"$LSREGISTER" -u "$DVD_APP" >/dev/null 2>&1 || true
		rm -rf "$DVD_APP"
		echo "Removed the old $DVD_APP."
	fi
	[ ! -e "$DVD_BIN" ] || sudo rm -f "$DVD_BIN"
	if [ -d "$DVD_CONFIG_DIR" ] && [ ! -e "$CONFIG_DIR" ]; then
		mv "$DVD_CONFIG_DIR" "$CONFIG_DIR"
		echo "Moved $DVD_CONFIG_DIR to $CONFIG_DIR."
	fi
}

# Removes /Applications/DVDaemonFinder.app (1.0) and its extension registration.
# Arguments: none
remove_legacy_app() {
	pluginkit -e ignore -i "$OLD_EXT_ID" >/dev/null 2>&1 || true
	[ ! -d "$OLD_APPEX" ] || pluginkit -r "$OLD_APPEX" || true
	if [ -d "$OLD_APP" ]; then
		"$LSREGISTER" -u "$OLD_APP" >/dev/null 2>&1 || true
		rm -rf "$OLD_APP"
		echo "Removed the old $OLD_APP."
	fi
}

# Copies the staged app to /Applications and registers the Finder extension.
# Running copies of the extension are killed so no old build keeps serving the menu.
# Arguments: none (needs STAGE from stage_app)
install_app() {
	[ ! -d "$APPEX" ] || pluginkit -r "$APPEX" || true
	rm -rf "$APP"
	ditto "$STAGE/Emigre.app" "$APP"
	rm -rf "$STAGE"
	# Every running copy (old and new hosts), so no old build keeps serving the menu.
	pkill -x EmigreFinderExtension || true
	"$LSREGISTER" -f -R -trusted "$APP"
	pluginkit -a "$APPEX" || echo "warning: could not register the Finder extension" >&2
	pluginkit -e use -i "$EXT_ID" || true
}

# Waits up to 5 s for pluginkit to show the Finder extension as enabled.
# Arguments: none
# Returns: 0 if enabled, 1 if not.
extension_enabled() {
	for _ in 1 2 3 4 5; do
		pluginkit -m -i "$EXT_ID" | grep -q '^+' && return 0
		sleep 1
	done
	return 1
}

# Builds, signs and installs everything, then starts the agent. sudo is asked
# for first so a failure leaves the running install alone. The ad-hoc signature
# changes on every build, so privacy permissions must be re-added afterwards.
# Arguments: none
full_install() {
	build
	stage_app
	# sudo first: if it fails, whatever is running now stays running.
	sudo mkdir -p /usr/local/bin
	quit_app
	stop_agent "$LABEL"
	sudo install -m 755 -o root -g wheel "$BUILT" "$BIN"
	[ ! -e "$OLD_BIN" ] || sudo rm -f "$OLD_BIN"
	# An ad-hoc signature changes on every rebuild, so permissions must be re-added.
	# A certificate in the login keychain is not visible to root, so sign a copy.
	if [ "$SIGN_IDENTITY" = "-" ]; then
		sudo codesign --force --sign - --identifier "$LABEL.daemon" "$BIN"
	else
		codesign --force --sign "$SIGN_IDENTITY" --identifier "$LABEL.daemon" "$BUILT"
		sudo install -m 755 -o root -g wheel "$BUILT" "$BIN"
	fi
	# Before --init-config, so a DVDaemon config is moved instead of replaced.
	remove_dvdaemon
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
		echo "warning: enable Emigre in System Settings > General > Login Items & Extensions" >&2
	fi
	cat <<NEXT

Installed and started. Finish setup:
	1. Open /Applications/Emigre.app. Its Status pane shows what is missing.
	2. System Settings > Privacy & Security > Device Control and Data Access
		(called Accessibility before macOS 27)
	3. System Settings > Privacy & Security > Input Monitoring
	Enable EmigreDaemon in BOTH (remove an old emigred entry first). If it is not
	listed, click "+", press Cmd+Shift+G and enter $BIN
	4. Click Restart in Emigre.app (or: launchctl kickstart -k $DOMAIN/$LABEL)
Finder menu: right-click empty space in a Finder window.
Logs: /tmp/emigre.err.log
Config: $CONFIG_DIR/config.json
NEXT
}

# Mirrors Uninstall... in Emigre.app: stops the agent, removes the plist,
# unregisters the extension, trashes the config and the app, deletes the binary.
# Arguments: none
uninstall() {
	quit_app
	stop_agent "$LABEL"
	# Clears a "disabled" override, so a later install starts normally.
	launchctl enable "$DOMAIN/$LABEL" 2>/dev/null || true
	rm -f "$PLIST"
	pluginkit -e ignore -i "$EXT_ID" >/dev/null 2>&1 || true
	[ ! -d "$APPEX" ] || pluginkit -r "$APPEX" || true
	pkill -x EmigreFinderExtension || true
	remove_legacy_app
	local stamp
	stamp="$(date +%Y-%m-%d-%H%M%S)"
	if [ -d "$CONFIG_DIR" ]; then
		mv "$CONFIG_DIR" "$HOME/.Trash/emigre-config-$stamp"
		echo "Moved $CONFIG_DIR to the Trash."
	fi
	if [ -d "$APP" ]; then
		"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
		mv "$APP" "$HOME/.Trash/Emigre-$stamp.app"
		echo "Moved $APP to the Trash."
	fi
	if [ -e "$BIN" ]; then
		sudo rm -f "$BIN"
		echo "Removed $BIN."
	fi
	[ ! -e "$OLD_BIN" ] || sudo rm -f "$OLD_BIN"
	echo "Uninstalled. Remove EmigreDaemon from Device Control and Data Access and Input Monitoring in System Settings."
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
