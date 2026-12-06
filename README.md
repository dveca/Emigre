# DVDaemon

macOS background utility. Replaces WinZoom. Two parts that are kept apart:

- **`dvdaemon`** (`/usr/local/bin/dvdaemon`, LaunchAgent `com.dveca.dvdaemon`): the
	headless service that does all the work. It keeps running whether or not the app is open.
- **`DVDaemon.app`** (`/Applications/DVDaemon.app`): the Settings and Control Center
	window, and the host of the Finder extension. Closing it quits it; nothing stays in
	the Dock or the menu bar, and the service and the Finder menu keep working.

What dvdaemon does:

- **Scroll zoom**: Control + scroll sends Cmd +/-. Apps in `excludedBundleIDs` (REAPER) are untouched.
- **Hotkeys**: Ctrl+Opt+Cmd+S opens System Settings; Ctrl+Opt+Cmd+Q quits all regular apps
	except Finder; plus your own shell command hotkeys.
- **Finder menu**: extra items when you right-click empty space in a Finder window.

## Install

Needs macOS 14 or later and the Command Line Tools.

```bash
./install.sh
```

Then open DVDaemon.app. Its Status pane shows each permission with a button that
opens the right System Settings pane. Enable `/usr/local/bin/dvdaemon` under
Accessibility and Input Monitoring, then click Restart. After a rebuild, remove and
re-add both entries (see "Permissions and limits").

`./install.sh` replaces the 1.0 host app `/Applications/DVDaemonFinder.app`: it
unregisters its extension and deletes it. `config.json` and templates are never touched.

Other commands:

- `./install.sh --disable` / `--enable`: stop or start the agent and the Finder extension.
	Off stays off across restarts. The app's master switch does the same.
- `./install.sh --uninstall`: remove everything; the config folder and the app go to the Trash.

The agent restarts after a failure, not after a clean exit.

## DVDaemon.app

- **Status**: master On/Off switch (`launchctl enable` + `bootstrap` / `disable` +
	`bootout`; nothing is uninstalled and permissions are kept), Restart
	(`launchctl kickstart -k`), Uninstall..., and live checks for Accessibility, Input
	Monitoring, the Finder extension, the event tap and the config file. dvdaemon reports
	its own permissions over the `com.dveca.dvdaemon.control` XPC service, which accepts
	only the installed app.
- **Scroll Zoom**, **Hotkeys**, **Finder Menu**: editors for `config.json`. Every
	control has a tooltip and a hint. Hotkeys are recorded by pressing them; dvdaemon
	pauses its own hotkeys while you record (at most 60 seconds).
- **Diagnostics**: open the logs and the config, run `dvdaemon --check-config`.

Edits are saved with Save (Cmd+S) or dropped with Revert. Saving changes only the keys
you edited: key order, unknown keys and the layout of the file are kept. The app checks
the file with dvdaemon's own parser first, refuses duplicate shortcuts, and then shows
whether dvdaemon applied it. If another program changed the file meanwhile, it asks
which version to keep.

## Config

`~/.config/dvdaemon/config.json`, reloaded within a second of a save. Invalid files are
rejected as a whole and the previous settings stay. Check with `dvdaemon --check-config`.

`zoom.enabled` turns scroll zoom on or off. Each hotkey has `enabled`, `keyCode`, and
`modifiers` (`control`, `option`, `command`, `shift`). A hotkey entry that is written
out without `enabled` is on; a built-in hotkey that is not in the file keeps its default.

### Custom hotkeys

Add entries to `hotkeys.custom`. `name`, `keyCode`, `modifiers` and `command` are
required; `enabled` is optional (default true):

```json
"custom": [
	{ "name": "New Terminal Window", "enabled": true, "keyCode": 17,
		"modifiers": ["control", "option", "command"], "command": "open -na Terminal" }
]
```

Commands run with `/bin/zsh -c` from your home folder, with the LaunchAgent's
limited `PATH` (use full paths for Homebrew tools). Invalid entries are skipped
and logged. Restarting the agent may stop commands that are still running.

## Finder menu

The sandboxed Finder Sync extension lives in `DVDaemon.app/Contents/PlugIns`. It sends
actions to the dvdaemon agent over XPC; launchd starts the agent if needed.

- **New File**: txt, md, rtf, sh, lua, swift, empty zip, and every regular file in
	`~/.config/dvdaemon/templates/` (for example .docx or .xlsx; 50 MB at most). The app
	can add templates and create a blank Word (.docx) template.
- **Open Here**: Terminal, Visual Studio Code, Xcode (installed ones only), plus your own apps.
- **Copy Path**: plain, shell-escaped, or a `cd` command.
- **Paste Clipboard as File**: a timestamped .png or .txt.
- **Paste as Symlink / Alias** (when files are copied) and **New Link**.
- **Toggle Hidden Files**: sends Finder its own Cmd+Shift+. shortcut.

The optional `finder` section of the config (all keys optional):

```json
"finder": {
	"enabled": true,
	"newFile": { "enabled": true, "types": ["txt", "md", "rtf", "sh", "lua", "swift", "zip"],
		"renameAfterCreate": true, "executableScripts": true },
	"openHere": { "enabled": true, "terminalBundleID": "com.apple.Terminal",
		"apps": ["terminal", "vscode", "xcode"] },
	"copyPath": true, "pasteAsFile": true, "links": true, "toggleHiddenFiles": true
}
```

`links` is the default for `pasteLinks` (Paste as Symlink / Alias) and `newLink` (the
New Link submenu); either can be set on its own, for example `"newLink": false`.

`openHere.apps` is the menu, in order. Each entry is a shorthand (`"terminal"`,
`"vscode"`, `"xcode"`) or a custom object:

```json
"apps": ["terminal", "vscode", "xcode", { "label": "Claude", "app": "Claude" }]
```

`label` is the menu title. `app` is an application name, a bundle identifier
(`com.anthropic.claudefordesktop`) or a full `.app` path. The folder is opened
with that app, like `open -a`; what it does with it is up to the app. Entries
whose app is not installed are left out.

### Finder hotkeys

Off by default. They act on the front Finder window and beep if Finder is not in
front. To turn one on, add it under `hotkeys` (or use the Hotkeys pane):

```json
"newTextFile": { "enabled": true, "keyCode": 45, "modifiers": ["control", "option", "command"] }
```

| Name | Default keys (Ctrl+Opt+Cmd) |
|---|---|
| `newTextFile` | N |
| `openTerminalHere` | O |
| `copyFolderPath` | C |
| `toggleHiddenFiles` | H |

### Permissions and limits

- Accessibility is needed for the event tap, to start renaming and to toggle hidden files.
- macOS may ask once to let dvdaemon use Desktop, Documents, Downloads or other
	volumes, and (for hotkeys) to control Finder.
- With ad-hoc signing these grants reset on every rebuild. With a certificate:
	`DVD_SIGN_IDENTITY="Apple Development: ..." ./install.sh`
- `config.json` and templates must be real files inside `~/.config/dvdaemon`;
	the sandbox cannot follow a symlink that leads elsewhere.
- No menu in places without a folder (Recents, AirDrop, search results).
- Extension log: `/usr/bin/log show --last 10m --predicate 'subsystem == "com.dveca.dvdaemon"'`
- If the menu is missing, check System Settings > General > Login Items &
	Extensions, then run `killall Finder` (or Diagnostics > Relaunch Finder).

### Reliability

dvdaemon re-enables its event tap at once when macOS disables it (timeout or user
input), checks it after sleep, screen wake and a switch back to your login session, and
every 10 seconds. A tap that cannot be recovered makes it exit, and launchd starts a
fresh process.

## Development

- `./Scripts/verify.sh` runs the release build, the ASCII and hard-tab checks, the
	"every control has help and caption" check, and the config compatibility checks.
- Tests need Xcode (the Command Line Tools lack the Swift Testing macro plugin):
	`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`
- SwiftUI's `@State` is a macro in recent SDKs that the Command Line Tools cannot
	expand, so view state lives in `ObservableObject`s (`@StateObject`, `@Published`).
- Every control in the app is one of the `DV...` wrappers in
	`Sources/DVDaemonApp/Views/Components.swift`, which require `help:` and `caption:`.

## Adding a handler

See `Sources/dvdaemon/Core/EventHandler.swift`.
