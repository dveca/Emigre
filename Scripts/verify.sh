#!/bin/bash
# Checks the repository rules and builds everything. Exits non-zero on a failure.
#	1. Release build of every product.
#	2. ASCII only, and no line indented with spaces, in every source, script,
#		plist and Markdown file.
#	3. Emigre.app uses only the DV control wrappers (help + caption required).
#	4. The built EmigreDaemon accepts the live config.
#	5. Unit tests, if Xcode is installed (default config, round trips, defaults).
set -uo pipefail

SRC_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$SRC_DIR" || exit 1
failed=0

# Records a failed check without stopping, so every check still runs.
# Arguments:
#	$*  the message to print
# Sets: failed=1, which makes the script exit non-zero at the end.
fail() {
	echo "FAIL: $*" >&2
	failed=1
}

echo "== Release build"
if swift build -c release >/dev/null 2>"$SRC_DIR/.build/verify-build.log"; then
	echo "ok"
else
	cat "$SRC_DIR/.build/verify-build.log" >&2
	fail "release build"
fi
BIN_DIR="$(swift build -c release --show-bin-path)"

FILES=$(git ls-files --cached --others --exclude-standard \
	-- '*.swift' '*.sh' '*.plist' '*.entitlements' '*.md' '.gitignore')

echo "== ASCII only"
bad=$(echo "$FILES" | LC_ALL=C xargs grep -n '[^[:print:][:space:]]' 2>/dev/null)
if [ -n "$bad" ]; then
	echo "$bad" >&2
	fail "non-ASCII characters"
else
	echo "ok"
fi

echo "== Hard tabs (no space-indented lines)"
bad=$(echo "$FILES" | xargs grep -nE '^ +[^ ]' 2>/dev/null)
if [ -n "$bad" ]; then
	echo "$bad" >&2
	fail "lines indented with spaces"
else
	echo "ok"
fi

echo "== Controls use the DV wrappers"
bad=$(grep -nE '(^|[^A-Za-z.])(Toggle|Button|Stepper|TextField|Picker|ColorPicker|Slider|Menu|SecureField)[[:space:]]*[({]' \
	-r Sources/EmigreApp --include '*.swift' \
	| grep -v 'Views/Components.swift' | grep -v 'Views/ShortcutRecorder.swift')
if [ -n "$bad" ]; then
	echo "$bad" >&2
	fail "plain SwiftUI controls outside Components.swift"
else
	echo "ok"
fi

echo "== Config compatibility"
# The default file is checked by the tests (EmigreDaemon ignores $HOME, so it
# cannot be pointed at a temporary folder here).
if [ -f "$HOME/.config/emigre/config.json" ]; then
	if "$BIN_DIR/EmigreDaemon" --check-config; then
		echo "ok: live config"
	else
		fail "the live config is rejected"
	fi
fi

echo "== Tests"
XCODE_DEV="/Applications/Xcode.app/Contents/Developer"
if [ -d "$XCODE_DEV" ]; then
	if DEVELOPER_DIR="$XCODE_DEV" swift test >"$SRC_DIR/.build/verify-test.log" 2>&1; then
		grep -E 'Test run with' "$SRC_DIR/.build/verify-test.log" | tail -1
	else
		tail -30 "$SRC_DIR/.build/verify-test.log" >&2
		fail "tests"
	fi
else
	echo "skipped: Xcode is not installed"
fi

[ "$failed" -eq 0 ] && echo "All checks passed."
exit "$failed"
