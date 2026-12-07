// Role: Maps key codes to readable names for the hotkey UI.

import Carbon.HIToolbox
import EmigreShared
import Foundation

// Titles and descriptions for the built-in hotkeys.
enum HotkeyInfo {
	/// Gives a built-in hotkey its UI name.
	///
	/// - Parameter action: A built-in hotkey.
	/// - Returns: Its name in the UI.
	static func title(_ action: HotkeyAction) -> String {
		switch action {
		case .openSystemSettings: return "Open System Settings"
		case .quitAllApps: return "Quit All Apps"
		case .newTextFile: return "New Text File in Finder"
		case .openTerminalHere: return "Open Terminal Here"
		case .copyFolderPath: return "Copy Folder Path"
		case .toggleHiddenFiles: return "Toggle Hidden Files"
		}
	}

	/// Describes what a built-in hotkey does.
	///
	/// - Parameter action: A built-in hotkey.
	/// - Returns: A sentence about what it does.
	static func detail(_ action: HotkeyAction) -> String {
		switch action {
		case .openSystemSettings:
			return "Opens System Settings, or brings it to the front."
		case .quitAllApps:
			return "Asks every regular app except Finder to quit. Apps with unsaved work still ask first."
		case .newTextFile:
			return "Creates untitled.txt in the folder of the front Finder window. Beeps if Finder is not in front."
		case .openTerminalHere:
			return "Opens the front Finder window's folder in the terminal chosen under Finder Menu."
		case .copyFolderPath:
			return "Copies the path of the front Finder window's folder."
		case .toggleHiddenFiles:
			return "Shows or hides hidden files in Finder (Finder's own Cmd+Shift+.)."
		}
	}
}

// Human readable shortcuts, using the current keyboard layout for letters.
enum KeyNames {
	private static let special: [Int: String] = [
		kVK_Return: "Return", kVK_Tab: "Tab", kVK_Space: "Space", kVK_Delete: "Delete",
		kVK_Escape: "Esc", kVK_ForwardDelete: "Fwd Delete", kVK_Home: "Home", kVK_End: "End",
		kVK_PageUp: "Page Up", kVK_PageDown: "Page Down", kVK_Help: "Help",
		kVK_LeftArrow: "Left", kVK_RightArrow: "Right", kVK_UpArrow: "Up", kVK_DownArrow: "Down",
		kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
		kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
		kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
		kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
		kVK_ANSI_KeypadEnter: "Keypad Enter", kVK_ANSI_KeypadClear: "Keypad Clear",
		kVK_ANSI_KeypadDecimal: "Keypad .", kVK_ANSI_KeypadMultiply: "Keypad *",
		kVK_ANSI_KeypadPlus: "Keypad +", kVK_ANSI_KeypadDivide: "Keypad /",
		kVK_ANSI_KeypadMinus: "Keypad -", kVK_ANSI_KeypadEquals: "Keypad =",
		kVK_ANSI_Keypad0: "Keypad 0", kVK_ANSI_Keypad1: "Keypad 1", kVK_ANSI_Keypad2: "Keypad 2",
		kVK_ANSI_Keypad3: "Keypad 3", kVK_ANSI_Keypad4: "Keypad 4", kVK_ANSI_Keypad5: "Keypad 5",
		kVK_ANSI_Keypad6: "Keypad 6", kVK_ANSI_Keypad7: "Keypad 7", kVK_ANSI_Keypad8: "Keypad 8",
		kVK_ANSI_Keypad9: "Keypad 9"
	]

	private static let modifierTitles: [(name: String, title: String)] = [
		("control", "Ctrl"), ("option", "Opt"), ("shift", "Shift"), ("command", "Cmd")
	]

	/// Names a key for the UI.
	///
	/// - Parameter keyCode: A virtual key code.
	/// - Returns: A readable name: a fixed one for special keys, otherwise the character the current keyboard layout puts there.
	static func key(_ keyCode: Int) -> String {
		if let name = special[keyCode] {
			return name
		}
		return layoutCharacter(keyCode)?.uppercased() ?? "Key \(keyCode)"
	}

	/// Formats a whole shortcut for the UI.
	///
	/// - Parameters:
	///   - keyCode: A virtual key code.
	///   - modifiers: Names such as "control" and "command".
	/// - Returns: Text such as "Ctrl+Opt+Cmd+S", with modifiers in the usual macOS order.
	static func shortcut(keyCode: Int, modifiers: [String]) -> String {
		let parts = modifierTitles.filter { modifiers.contains($0.name) }.map { $0.title }
		return (parts + [key(keyCode)]).joined(separator: "+")
	}

	/// Translates a key code with the current layout and without dead keys, so the
	/// label matches the keycap and not a half-typed accent.
	/// - Parameter keyCode: A virtual key code.
	/// - Returns: The character, or nil if the layout has none.
	private static func layoutCharacter(_ keyCode: Int) -> String? {
		guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
			let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
		let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
		var deadKeys: UInt32 = 0
		var characters = [UniChar](repeating: 0, count: 4)
		var length = 0
		let status = data.withUnsafeBytes { raw -> OSStatus in
			guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
			return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
				OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count, &length, &characters)
		}
		guard status == noErr, length > 0 else { return nil }
		let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
		return text.isEmpty ? nil : text
	}
}
