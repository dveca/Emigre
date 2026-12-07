// Role: The Hotkeys pane: built-in and custom global shortcuts.

import EmigreShared
import SwiftUI

struct HotkeysView: View {
	@EnvironmentObject private var config: ConfigDocument

	/// The built-in hotkeys and the custom command section.
	var body: some View {
		PaneScroll {
			Hint("A hotkey's keys are swallowed globally while it is on. Shortcuts need Control, Option or Command. While you record one, EmigreDaemon pauses its hotkeys so the keys reach this window.")
			DVSection("Built-in Hotkeys") {
				ForEach(Array(HotkeyAction.allCases.enumerated()), id: \.element) { index, action in
					if index > 0 {
						DVDivider()
					}
					BuiltinHotkeyRow(action: action)
				}
			}
			ForEach(0..<config.customCount, id: \.self) { index in
				CustomHotkeySection(index: index, count: config.customCount)
			}
			DVSection("Custom Command Hotkeys",
				footer: "Commands run with /bin/zsh -c from your home folder, with the LaunchAgent's limited PATH: use full paths for Homebrew tools (/opt/homebrew/bin/...).") {
				DVButton("Add Custom Hotkey", systemImage: "plus",
					help: "Adds a hotkey that runs a shell command. It gets a free Ctrl+Opt+Cmd letter; record your own shortcut and enter the command.",
					caption: "Run a shell command from anywhere") {
					config.addCustom()
				}
			}
		}
	}
}

private struct BuiltinHotkeyRow: View {
	let action: HotkeyAction
	@EnvironmentObject private var config: ConfigDocument

	/// One built-in hotkey: switch, shortcut recorder and conflict message.
	var body: some View {
		let value = config.builtinHotkey(action)
		VStack(alignment: .leading, spacing: 6) {
			DVToggle(HotkeyInfo.title(action),
				isOn: Binding(get: { value.enabled }, set: { on in
					var next = value
					next.enabled = on
					config.setBuiltinHotkey(action, next)
				}),
				help: "\(HotkeyInfo.detail(action)) Turn off to give the keys back to apps.",
				caption: HotkeyInfo.detail(action))
			DVShortcutField(id: "builtin." + action.rawValue, keyCode: value.keyCode, modifiers: value.modifiers,
				conflict: config.conflict(for: value),
				help: "Click, then press the new shortcut for \(HotkeyInfo.title(action)). Esc cancels.",
				caption: "Click to record") { keyCode, modifiers in
				var next = value
				next.keyCode = keyCode
				next.modifiers = modifiers
				config.setBuiltinHotkey(action, next)
			}
			.opacity(value.enabled ? 1 : 0.6)
		}
		.padding(.vertical, 2)
	}
}

private struct CustomHotkeySection: View {
	let index: Int
	let count: Int
	@EnvironmentObject private var config: ConfigDocument

	/// Applies an edit to the custom hotkey at `index` and writes it back.
	/// - Parameter change: Edits the value in place.
	private func update(_ change: (inout CustomHotkeyValue) -> Void) {
		var value = config.custom(index)
		change(&value)
		config.setCustom(index, value)
	}

	/// The custom hotkeys: one editable row per entry and an Add button.
	var body: some View {
		let value = config.custom(index)
		DVSection(value.name.isEmpty ? "Custom Hotkey \(index + 1)" : value.name) {
			DVTextField("Name", text: Binding(get: { value.name }, set: { text in update { $0.name = text } }),
				prompt: "New Terminal Window",
				help: "A name for this hotkey, used in the log and in conflict messages.",
				caption: "Shown in logs")
			DVToggle("Enabled", isOn: Binding(get: { value.key.enabled }, set: { on in update { $0.key.enabled = on } }),
				help: "When off, the shortcut is ignored and its keys reach apps normally. The entry is kept.",
				caption: "Off keeps the entry but frees the keys")
			DVShortcutField(id: "custom.\(index)", keyCode: value.key.keyCode, modifiers: value.key.modifiers,
				conflict: config.conflict(for: value.key),
				help: "Click, then press the shortcut that runs this command. Esc cancels.",
				caption: "Click to record") { keyCode, modifiers in
				update {
					$0.key.keyCode = keyCode
					$0.key.modifiers = modifiers
				}
			}
			DVTextField("Command", text: Binding(get: { value.command }, set: { text in update { $0.command = text } }),
				prompt: "open -na Terminal", layout: .stacked, monospaced: true,
				help: "The shell command to run, for example open -na Terminal. EmigreDaemon does not wait for it to finish.",
				caption: "Runs with /bin/zsh -c in your home folder")
			HStack(spacing: 12) {
				DVButton("Move Up", systemImage: "arrow.up", help: "Moves this entry up in config.json.",
					caption: "Reorder") {
					config.moveCustom(index, by: -1)
				}
				.disabled(index == 0)
				DVButton("Move Down", systemImage: "arrow.down", help: "Moves this entry down in config.json.",
					caption: "Reorder") {
					config.moveCustom(index, by: 1)
				}
				.disabled(index >= count - 1)
				DVButton("Duplicate", systemImage: "plus.square.on.square",
					help: "Adds a copy below, turned off so it does not collide with this one.",
					caption: "Copy, starts off") {
					config.duplicateCustom(index)
				}
				Spacer()
				DVButton("Remove", systemImage: "trash", role: .destructive,
					help: "Deletes this custom hotkey (after you save).",
					caption: "Delete entry") {
					config.removeCustom(index)
				}
			}
		}
	}
}
