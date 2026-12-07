// Role: The theme section of config.json: presets, tokens and validation.

import Foundation

// The "theme" section of config.json. Only Emigre.app uses it; EmigreDaemon reads
// it to report problems. A bad value is a warning, never a reason to reject the
// file, so a typo in a color cannot stop scroll zoom or the hotkeys.
//
//	"theme": { "preset": "VS Code Dark", "accentColor": "#007ACC", ... }
//
// A token that is written out wins over the preset's value.
public struct ThemeConfig: Equatable {
	public static let defaultPreset = "VS Code Dark"
	// Follows the macOS light or dark appearance; it has no hex values.
	public static let systemPreset = "System"

	// In the order they are written to config.json.
	public static let tokenKeys = [
		"windowBackground", "sidebarBackground", "cardBackground", "cardBorder",
		"primaryText", "secondaryText", "accentColor", "successColor", "warningColor"
	]

	// Name and values, in the order the app lists them. System has none.
	public static let presets: [(name: String, tokens: [String: String])] = [
		("VS Code Dark", [
			"windowBackground": "#1E1E1E", "sidebarBackground": "#252526", "cardBackground": "#2D2D30",
			"cardBorder": "#3C3C3C", "primaryText": "#CCCCCC", "secondaryText": "#9D9D9D",
			"accentColor": "#007ACC", "successColor": "#89D185", "warningColor": "#CCA700"
		]),
		("One Dark", [
			"windowBackground": "#282C34", "sidebarBackground": "#21252B", "cardBackground": "#2C313A",
			"cardBorder": "#3E4451", "primaryText": "#ABB2BF", "secondaryText": "#7F848E",
			"accentColor": "#61AFEF", "successColor": "#98C379", "warningColor": "#E5C07B"
		]),
		("Solarized Dark", [
			"windowBackground": "#002B36", "sidebarBackground": "#073642", "cardBackground": "#0A3F4C",
			"cardBorder": "#124A57", "primaryText": "#93A1A1", "secondaryText": "#708C93",
			"accentColor": "#268BD2", "successColor": "#859900", "warningColor": "#B58900"
		]),
		("macOS Light", [
			"windowBackground": "#F5F5F7", "sidebarBackground": "#EBEBED", "cardBackground": "#FFFFFF",
			"cardBorder": "#D9D9DE", "primaryText": "#1D1D1F", "secondaryText": "#6E6E73",
			"accentColor": "#007AFF", "successColor": "#248A3D", "warningColor": "#C77700"
		]),
		(systemPreset, [:])
	]

	public static var presetNames: [String] {
		presets.map { $0.name }
	}

	public static func presetTokens(_ name: String) -> [String: String] {
		presets.first { $0.name == name }?.tokens ?? [:]
	}

	public var preset = ThemeConfig.defaultPreset
	// Valid tokens written in the file, normalized to upper case.
	public var tokens: [String: String] = [:]

	public init() {}

	// The value to draw with: the file's token, else the preset's. Nil for
	// System without an override.
	public func value(_ key: String) -> String? {
		tokens[key] ?? ThemeConfig.presetTokens(preset)[key]
	}

	public var summary: String {
		let custom = ThemeConfig.tokenKeys.filter { tokens[$0] != nil && tokens[$0] != ThemeConfig.presetTokens(preset)[$0] }
		return "preset=\"\(preset)\"" + (custom.isEmpty ? "" : " custom=" + custom.joined(separator: ","))
	}

	// "#RRGGBB" or "#RRGGBBAA", upper-cased; nil if it is neither.
	public static func normalizedHex(_ text: String) -> String? {
		let trimmed = text.trimmingCharacters(in: .whitespaces)
		guard trimmed.hasPrefix("#") else { return nil }
		let digits = trimmed.dropFirst()
		guard digits.count == 6 || digits.count == 8,
			digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
		return "#" + digits.uppercased()
	}

	// Red, green, blue and alpha from 0 to 1.
	public static func components(_ hex: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
		guard let normal = normalizedHex(hex), let value = UInt64(normal.dropFirst(), radix: 16) else { return nil }
		let hasAlpha = normal.count == 9
		let rgb = hasAlpha ? value >> 8 : value
		return (Double((rgb >> 16) & 0xFF) / 255, Double((rgb >> 8) & 0xFF) / 255, Double(rgb & 0xFF) / 255,
			hasAlpha ? Double(value & 0xFF) / 255 : 1)
	}

	// Never throws: unknown presets, keys and malformed colors are warnings.
	public static func parse(_ value: Any, _ warnings: inout [String]) -> ThemeConfig {
		var config = ThemeConfig()
		guard let object = value as? [String: Any] else {
			warnings.append("theme must be an object; ignored")
			return config
		}
		warnUnknownKeys(object, known: Set(tokenKeys + ["preset"]), in: "theme.", &warnings)
		if let raw = object["preset"] {
			if let name = raw as? String, presetNames.contains(name) {
				config.preset = name
			} else {
				warnings.append("theme.preset: unknown preset \(raw); using \(defaultPreset)")
			}
		}
		for key in tokenKeys {
			guard let raw = object[key] else { continue }
			if let text = raw as? String, let hex = normalizedHex(text) {
				config.tokens[key] = hex
			} else {
				warnings.append("theme.\(key): not a #RRGGBB color; ignored")
			}
		}
		return config
	}

	// The theme object after choosing a preset. Keys the app does not know are
	// kept. A named preset writes all of its tokens, so the file shows every
	// color and each can be edited by hand; System writes none.
	public static func node(selecting name: String, in existing: JSONNode?) -> JSONNode {
		var members = existing?.members ?? []
		members.removeAll { $0.key == "preset" || tokenKeys.contains($0.key) }
		var result = [JSONMember("preset", .string(name))]
		let values = presetTokens(name)
		for key in tokenKeys {
			if let hex = values[key] {
				result.append(JSONMember(key, .string(hex)))
			}
		}
		return .object(result + members, inline: false)
	}
}
