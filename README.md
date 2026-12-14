# Emigre

macOS background utility. Replaces WinZoom. Two parts that are kept apart:

- **`EmigreDaemon`** (`/usr/local/bin/EmigreDaemon`, LaunchAgent `com.donveca.Emigre`): the
	headless service that does all the work. It keeps running whether or not the app is open.
- **`Emigre.app`** (`/Applications/Emigre.app`): the Settings and Control Center
	window, and the host of the Finder extension. Closing it quits it; nothing stays in
	the Dock or the menu bar, and the service and the Finder menu keep working.

What EmigreDaemon does:

- **Scroll zoom**: Control + scroll sends Cmd +/-. Apps in `excludedBundleIDs` (REAPER) are untouched.
- **Hotkeys**: Ctrl+Opt+Cmd+S opens System Settings; Ctrl+Opt+Cmd+Q quits all regular apps
	except Finder; plus your own shell command hotkeys.
- **Finder menu**: extra items when you right-click empty space in a Finder window.

## Install

Needs macOS 14 or later and the Command Line Tools.

```bash
./install.sh
```

Then open Emigre.app. Its Status pane shows each permission with a button that
opens the right System Settings pane. Enable `/usr/local/bin/EmigreDaemon` under
Privacy & Security > **Device Control and Data Access** (called Accessibility before
macOS 27) and **Input Monitoring**, then click Restart. After a rebuild, remove and
re-add both entries (see "Permissions and limits").

`./install.sh` replaces the 1.0 host app `/Applications/DVDaemonFinder.app`: it
unregisters its extension and deletes it. `config.json` and templates are never touched.

Other commands:

- `./install.sh --disable` / `--enable`: stop or start the agent and the Finder extension.
	Off stays off across restarts. The app's master switch does the same.
- `./install.sh --uninstall`: remove everything; the config folder and the app go to the Trash.

The agent restarts after a failure, not after a clean exit.

## Emigre.app

- **Status**: master On/Off switch (`launchctl enable` + `bootstrap` / `disable` +
	`bootout`; nothing is uninstalled and permissions are kept), Restart
	(`launchctl kickstart -k`), Uninstall..., and live checks for Device Control and Data
	Access, Input Monitoring, the Finder extension, the event tap and the config file. EmigreDaemon reports
	its own permissions over the `com.donveca.Emigre.control` XPC service, which accepts
	only the installed app.
- **Scroll Zoom**, **Hotkeys**, **Finder Menu**: editors for `config.json`. Each has its
	own on/off switch at the top (`zoom.enabled`, `hotkeys.enabled`, `finder.enabled`);
	while it is off, the settings below stay visible but dimmed. Every control has a
	tooltip and a hint. Hotkeys are recorded by pressing them; EmigreDaemon pauses its own
	hotkeys while you record (at most 60 seconds).
- **Appearance**: the color theme (see "Theme").
- **Diagnostics**: open the logs and the config, run `EmigreDaemon --check-config`.

Cmd+1 to Cmd+8 switch panes. Edits are saved with File > Save (Cmd+S) or dropped with
Revert; File > Reload from Disk (Cmd+R) reads the file again (it asks first if you have
unsaved changes). Saving changes only the keys
you edited: key order, unknown keys and the layout of the file are kept. The app checks
the file with EmigreDaemon's own parser first, refuses duplicate shortcuts, and then shows
whether EmigreDaemon applied it. If another program changed the file meanwhile, it asks
which version to keep.

## Displays after wake

With `displays.redetectAfterWake` on (default; the **Displays** pane in Emigre.app),
EmigreDaemon remembers the connected displays. If one is missing after a wake, it asks
macOS to detect displays every 5 seconds for up to 30 seconds, then restores the
arrangement, resolution and refresh rate. Rotation is left to macOS. The memory is lost
when EmigreDaemon restarts.

Detection uses the private `SLSDetectDisplays` call. It cannot reset a USB port or a
dock, so a monitor that only returns after replugging may still need it.

## Waking from sleep

On sleep and wake EmigreDaemon drops partial scroll and click state. A key release can be
lost while the keyboard comes back, so key repeats are dropped until you press a key more
than 1.5 s after the wake (or release the repeating key); the first one dropped also gets
a synthetic key release. During those 1.5 s EmigreDaemon posts no other keys. Single key
presses always pass. The log says `wake guard: suppressed ...` when this happens.

## Config

`~/.config/emigre/config.json`, reloaded within a second of a save. Invalid files are
rejected as a whole and the previous settings stay. Check with `EmigreDaemon --check-config`.

`zoom.enabled` turns scroll zoom on or off; `hotkeys.enabled` (default true) turns
every hotkey off at once without changing them. Each hotkey has `enabled`, `keyCode`, and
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

The sandboxed Finder Sync extension lives in `Emigre.app/Contents/PlugIns`. It sends
actions to the EmigreDaemon agent over XPC; launchd starts the agent if needed.

- **New File**: txt, md, rtf, sh, lua, swift, Word Document (.docx, only while Microsoft
	Word is installed), and every regular file in `~/.config/emigre/templates/` (for
	example .xlsx; 50 MB at most). An empty .zip is available too, but only when `"zip"`
	is listed in `types`. The app can add templates and create a blank Word template.
- **Open Here**: Terminal, Visual Studio Code, Xcode (installed ones only), plus your own
	apps. Hidden when you right-click inside `~/Desktop`, unless `showOnDesktop` is true.
- **Copy Path**: copies the folder's path. A path with spaces or shell characters
	(`$ ! & * ( ) [ ] { } | ; < > ? # ~ ^ = %`, quotes, backslash) is wrapped in single
	quotes, so it pastes into Terminal as is.
- **Paste Clipboard as File**: a timestamped .png or .txt.
- **Paste as Symlink / Alias** (when files are copied) and **New Link**.
- **Toggle Hidden Files**: sends Finder its own Cmd+Shift+. shortcut.

The optional `finder` section of the config (all keys optional):

```json
"finder": {
	"enabled": true,
	"newFile": { "enabled": true, "types": ["txt", "md", "rtf", "sh", "lua", "swift", "docx"],
		"renameAfterCreate": true, "executableScripts": true },
	"openHere": { "enabled": true, "terminalBundleID": "com.apple.Terminal",
		"apps": ["terminal", "vscode", "xcode"], "showOnDesktop": false },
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

- Device Control and Data Access (Privacy & Security; called Accessibility before
	macOS 27) is needed for the event tap, to start renaming and to toggle hidden files.
- macOS may ask once to let EmigreDaemon use Desktop, Documents, Downloads or other
	volumes, and (for hotkeys) to control Finder.
- With ad-hoc signing these grants reset on every rebuild. To keep them, create a
	Code Signing certificate named `Emigre Local Dev` (Keychain Access > Certificate
	Assistant) and trust it for code signing; the scripts pick it up. Or name another:
	`EMIGRE_SIGN_IDENTITY="Apple Development: ..." ./install.sh`
- `config.json` and templates must be real files inside `~/.config/emigre`;
	the sandbox cannot follow a symlink that leads elsewhere.
- No menu in places without a folder (Recents, AirDrop, search results).
- Extension log: `/usr/bin/log show --last 10m --predicate 'subsystem == "com.donveca.Emigre"'`
- If the menu is missing, check System Settings > General > Login Items &
	Extensions, then run `killall Finder` (or Diagnostics > Relaunch Finder).

### Reliability

EmigreDaemon re-enables its event tap at once when macOS disables it (timeout or user
input), checks it after sleep, screen wake and a switch back to your login session, and
every 10 seconds. A tap that cannot be recovered makes it exit, and launchd starts a
fresh process.

## Theme

Emigre.app is dark by default. The optional `theme` section picks a preset and may
override any of nine colors (`#RRGGBB` or `#RRGGBBAA`). EmigreDaemon ignores it, and a bad
value only produces a warning:

```json
"theme": {
	"preset": "VS Code Dark",
	"windowBackground": "#1E1E1E", "sidebarBackground": "#252526", "cardBackground": "#2D2D30",
	"cardBorder": "#3C3C3C", "primaryText": "#CCCCCC", "secondaryText": "#9D9D9D",
	"accentColor": "#007ACC", "successColor": "#89D185", "warningColor": "#CCA700"
}
```

Presets: `VS Code Dark` (the default when the section is missing), `One Dark`,
`Solarized Dark`, `macOS Light`, and `System`, which follows the macOS light or dark
appearance. Choosing a named preset in the Appearance pane writes all nine colors so
each can be changed; System writes only the name. A color that is not written out
comes from the preset.

## Development

- `./Scripts/verify.sh` runs the release build, the ASCII and hard-tab checks, the
	"every control has help and caption" check, and the config compatibility checks.
- Tests need Xcode (the Command Line Tools lack the Swift Testing macro plugin):
	`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`
- SwiftUI's `@State` is a macro in recent SDKs that the Command Line Tools cannot
	expand, so view state lives in `ObservableObject`s (`@StateObject`, `@Published`).
- Every control in the app is one of the `DV...` wrappers in
	`Sources/EmigreApp/Views/Components.swift`, which require `help:` and `caption:`.

## Adding a handler

See `Sources/EmigreDaemon/Core/EventHandler.swift`.
