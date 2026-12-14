// Role: The whole config.json as one value: one property per section.

import Foundation

// One property per handler section.
public struct AppConfig {
	public var zoom = ZoomConfig()
	public var hotkeys = HotkeyConfig()
	public var finder = FinderConfig()
	public var folderSnap = FolderSnapConfig()
	public var displays = DisplaysConfig()
	// Only Emigre.app draws with it.
	public var theme = ThemeConfig()

	/// Creates a configuration with every section at its defaults.
	public init() {}

	/// One line per section, for the daemon log.
	public var summary: String {
		"zoom: \(zoom.summary)\nhotkeys: \(hotkeys.summary)\nfinder: \(finder.summary)\nfolderSnap: \(folderSnap.summary)\ndisplays: \(displays.summary)\ntheme: \(theme.summary)"
	}
}

/// Reads one top-level section.
/// - Parameters:
///   - root: The parsed top-level object.
///   - name: The section key.
/// - Returns: The section object, or nil if it is absent or null.
/// - Throws: ConfigError if the value is not an object.
private func section(_ root: [String: Any], _ name: String) throws -> [String: Any]? {
	guard let value = root[name], !(value is NSNull) else { return nil }
	guard let object = value as? [String: Any] else {
		throw ConfigError(reason: "\(name) must be an object")
	}
	return object
}

/// Parses and validates a whole config file. The file is accepted or rejected as
/// a whole; nothing is clamped or partly applied.
/// - Parameter data: The file contents.
/// - Returns: The configuration and any non-fatal warnings (such as unknown keys).
/// - Throws: ConfigError describing the first fatal problem.
public func parseConfig(_ data: Data) throws -> (config: AppConfig, warnings: [String]) {
	guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
		throw ConfigError(reason: "malformed JSON or not an object")
	}
	var config = AppConfig()
	var warnings: [String] = []
	warnUnknownKeys(root, known: ["version", "zoom", "hotkeys", "finder", "folderSnap", "displays", "theme"], in: "", &warnings)
	if let version = root["version"], (version as? NSNumber)?.doubleValue != 1 {
		throw ConfigError(reason: "version must be 1")
	}
	if let object = try section(root, "zoom") {
		config.zoom = try ZoomConfig.parse(object, &warnings)
	}
	if let object = try section(root, "hotkeys") {
		config.hotkeys = try HotkeyConfig.parse(object, &warnings)
	}
	if let object = try section(root, "finder") {
		config.finder = try FinderConfig.parse(object, &warnings)
	}
	// Absent in files written before FolderSnap: the defaults apply.
	if let object = try section(root, "folderSnap") {
		config.folderSnap = try FolderSnapConfig.parse(object, &warnings)
	}
	if let object = try section(root, "displays") {
		config.displays = try DisplaysConfig.parse(object, &warnings)
	}
	if let value = root["theme"], !(value is NSNull) {
		config.theme = ThemeConfig.parse(value, &warnings)
	}
	return (config, warnings)
}

/// Reads and parses the live config file.
/// - Returns: The configuration and any warnings.
/// - Throws: ConfigError if the file cannot be read or is invalid.
public func loadConfigFile() throws -> (config: AppConfig, warnings: [String]) {
	try parseConfig(readConfigData())
}

/// Formats a value as JSON text.
///
/// - Parameter value: A JSON-compatible value.
/// - Returns: The value as JSON text, without escaping slashes.
private func jsonLiteral(_ value: Any) -> String {
	let data = try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
	return String(decoding: data, as: UTF8.self)
}

/// Builds the text of a new config.json.
/// - Parameter legacy: Zoom values from an old WinZoom file; they replace the defaults.
/// - Returns: The file text, tab indented.
public func initialConfigText(legacy: [String: Any] = [:]) -> String {
	let zoom = ZoomConfig.fileDefaults.map { key, fallback in
		"\t\t\(jsonLiteral(key)): \(jsonLiteral(legacy[key] ?? fallback))"
	}.joined(separator: ",\n")
	return """
	{
		"version": 1,
		"zoom": {
	\(zoom)
		},
		"hotkeys": {
			"openSystemSettings": { "enabled": true, "keyCode": 1, "modifiers": ["control", "option", "command"] },
			"quitAllApps": { "enabled": true, "keyCode": 12, "modifiers": ["control", "option", "command"] },
			"newTextFile": { "enabled": false, "keyCode": 45, "modifiers": ["control", "option", "command"] },
			"openTerminalHere": { "enabled": false, "keyCode": 31, "modifiers": ["control", "option", "command"] },
			"copyFolderPath": { "enabled": false, "keyCode": 8, "modifiers": ["control", "option", "command"] },
			"toggleHiddenFiles": { "enabled": false, "keyCode": 4, "modifiers": ["control", "option", "command"] }
		},
	\(FinderConfig.fileDefaults),
	\(FolderSnapConfig.fileDefaults),
	\(DisplaysConfig.fileDefaults)
	}

	"""
}
