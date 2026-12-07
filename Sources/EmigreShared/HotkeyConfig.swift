// Role: The hotkeys section of config.json: parsing, validation and conflict checks.

import CoreGraphics
import Foundation

public enum HotkeyAction: String, CaseIterable {
	case openSystemSettings
	case quitAllApps
	// These act on the folder of the front Finder window.
	case newTextFile
	case openTerminalHere
	case copyFolderPath
	case toggleHiddenFiles
}

// In the order they are written to config.json.
public let modifierFlags: [(name: String, flag: CGEventFlags)] = [
	("control", .maskControl), ("option", .maskAlternate),
	("command", .maskCommand), ("shift", .maskShift)
]
public let allModifiers = modifierFlags.reduce(CGEventFlags()) { $0.union($1.flag) }

public struct Hotkey: Equatable {
	public var enabled = true
	public var keyCode: Int64
	public var modifiers: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]

	/// Creates a hotkey.
	///
	/// - Parameters:
	///   - enabled: Whether the hotkey is active.
	///   - keyCode: The virtual key code, 0 to 127.
	///   - modifiers: The modifiers that must be held, and no others.
	public init(enabled: Bool = true, keyCode: Int64,
		modifiers: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]) {
		self.enabled = enabled
		self.keyCode = keyCode
		self.modifiers = modifiers
	}

	/// Two shortcuts collide when these match.
	/// - Returns: The key code and modifier bits as text.
	public var shortcutID: String {
		"\(keyCode)/\(modifiers.rawValue)"
	}

	/// The held modifiers as the names used in config.json, in file order.
	public var modifierNames: [String] {
		modifierFlags.filter { modifiers.contains($0.flag) }.map { $0.name }
	}

	/// A short text such as "control+option+command+keyCode 1", for the log.
	public var summary: String {
		"\(modifierNames.joined(separator: "+"))+keyCode \(keyCode)"
	}
}

// A user-defined shortcut that runs a shell command.
public struct CustomHotkey {
	public var name: String
	public var key: Hotkey
	public var command: String
}

/// Checks a key code from the file.
/// - Parameters:
///   - code: The number written in config.json.
///   - name: The key path, for the error message.
/// - Returns: The code as the event tap reports it.
/// - Throws: ConfigError if it is outside 0 to 127.
public func parseKeyCode(_ code: Int, _ name: String) throws -> Int64 {
	guard (0...127).contains(code) else {
		throw ConfigError(reason: "\(name).keyCode must be 0 to 127")
	}
	return Int64(code)
}

/// Converts modifier names to event flags.
/// - Parameters:
///   - names: Names such as "control" and "option".
///   - name: The key path, for the error message.
/// - Returns: The combined flags.
/// - Throws: ConfigError for an unknown name, or when no Control, Option or Command is included.
public func parseModifiers(_ names: [String], _ name: String) throws -> CGEventFlags {
	var flags = CGEventFlags()
	for modifier in names {
		guard let match = modifierFlags.first(where: { $0.name == modifier }) else {
			throw ConfigError(reason: "\(name): unknown modifier \"\(modifier)\"")
		}
		flags.insert(match.flag)
	}
	// A bare or Shift-only key would hijack normal typing.
	guard !flags.subtracting(.maskShift).isEmpty else {
		throw ConfigError(reason: "\(name) needs control, option or command")
	}
	return flags
}

public struct HotkeyConfig {
	// Used when an entry is absent from the file. The Finder hotkeys are off.
	public static let defaults: [HotkeyAction: Hotkey] = [
		.openSystemSettings: Hotkey(keyCode: 1),
		.quitAllApps: Hotkey(keyCode: 12),
		.newTextFile: Hotkey(enabled: false, keyCode: 45),
		.openTerminalHere: Hotkey(enabled: false, keyCode: 31),
		.copyFolderPath: Hotkey(enabled: false, keyCode: 8),
		.toggleHiddenFiles: Hotkey(enabled: false, keyCode: 4)
	]

	// hotkeys.enabled: off turns every hotkey off at once; each keeps its setting.
	public var enabled = true
	public var bindings = HotkeyConfig.defaults
	public var custom: [CustomHotkey] = []

	/// Creates a configuration with the default shortcuts.
	public init() {}

	/// One line listing every shortcut, for the daemon log.
	public var summary: String {
		let builtIn = HotkeyAction.allCases.map { action in
			let key = bindings[action]!
			return "\(action.rawValue)=" + (key.enabled ? key.summary : "off")
		}
		let user = custom.map {
			"custom \"\($0.name)\"=" + ($0.key.enabled ? $0.key.summary : "off")
		}
		return (enabled ? "" : "(all off) ") + (builtIn + user).joined(separator: " ")
	}

	private struct Raw: Decodable {
		var enabled: Bool?
		var keyCode: Int?
		var modifiers: [String]?
	}

	// "enabled" is optional and defaults to true; the other fields are required.
	private struct RawCustom: Decodable {
		var name: String
		var enabled: Bool?
		var keyCode: Int
		var modifiers: [String]
		var command: String
	}

	/// Validates the hotkeys section. Two enabled built-in shortcuts that match
	/// reject the whole file, because one of them could never fire.
	/// - Parameters:
	///   - object: The section's JSON object.
	///   - warnings: Receives non-fatal messages.
	/// - Returns: The configuration.
	/// - Throws: ConfigError for an invalid or conflicting entry.
	public static func parse(_ object: [String: Any], _ warnings: inout [String]) throws -> HotkeyConfig {
		let known = Set(HotkeyAction.allCases.map { $0.rawValue } + ["custom", "enabled"])
		warnUnknownKeys(object, known: known, in: "hotkeys.", &warnings)
		var config = HotkeyConfig()
		if let value = object["enabled"], !(value is NSNull) {
			guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
				throw ConfigError(reason: "hotkeys.enabled must be true or false")
			}
			config.enabled = number.boolValue
		}
		for action in HotkeyAction.allCases {
			let name = "hotkeys.\(action.rawValue)"
			guard let value = object[action.rawValue], !(value is NSNull) else { continue }
			guard let entry = value as? [String: Any] else {
				throw ConfigError(reason: "\(name) must be an object")
			}
			warnUnknownKeys(entry, known: ["enabled", "keyCode", "modifiers"], in: name + ".", &warnings)
			let raw = try decodeSection(Raw.self, entry, name)
			var key = config.bindings[action]!
			// An entry that is written out is on unless it says otherwise.
			key.enabled = raw.enabled ?? true
			if let code = raw.keyCode {
				key.keyCode = try parseKeyCode(code, name)
			}
			if let names = raw.modifiers {
				key.modifiers = try parseModifiers(names, name)
			}
			config.bindings[action] = key
		}
		let active = config.bindings.values.filter { $0.enabled }
		if Set(active.map { $0.shortcutID }).count != active.count {
			throw ConfigError(reason: "two hotkeys use the same shortcut")
		}
		if let value = object["custom"], !(value is NSNull) {
			config.parseCustom(value, &warnings)
		}
		return config
	}

	/// Adds the custom shortcuts. A bad or conflicting entry is skipped with a
	/// warning so one typo does not disable the others.
	/// - Parameters:
	///   - value: The value of the "custom" key.
	///   - warnings: Receives a message for each skipped entry.
	private mutating func parseCustom(_ value: Any, _ warnings: inout [String]) {
		guard let entries = value as? [Any] else {
			warnings.append("hotkeys.custom must be an array; ignored")
			return
		}
		var used = Set(bindings.values.filter { $0.enabled }.map { $0.shortcutID })
		for (index, element) in entries.enumerated() {
			let name = "hotkeys.custom[\(index)]"
			do {
				guard let entry = element as? [String: Any] else {
					throw ConfigError(reason: "\(name) must be an object")
				}
				warnUnknownKeys(entry, known: ["name", "enabled", "keyCode", "modifiers", "command"],
					in: name + ".", &warnings)
				for field in ["name", "keyCode", "modifiers", "command"] where entry[field] == nil {
					throw ConfigError(reason: "\(name) is missing \"\(field)\"")
				}
				let raw = try decodeSection(RawCustom.self, entry, name)
				guard !raw.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
					!raw.command.contains("\0") else {
					throw ConfigError(reason: "\(name).command is empty or invalid")
				}
				let key = Hotkey(
					enabled: raw.enabled ?? true,
					keyCode: try parseKeyCode(raw.keyCode, name),
					modifiers: try parseModifiers(raw.modifiers, name))
				if key.enabled && !used.insert(key.shortcutID).inserted {
					throw ConfigError(reason: "\(name) repeats another shortcut")
				}
				custom.append(CustomHotkey(name: raw.name, key: key, command: raw.command))
			} catch {
				let reason = (error as? ConfigError)?.reason ?? "\(name): \(error.localizedDescription)"
				warnings.append("\(reason); entry skipped")
			}
		}
	}
}
