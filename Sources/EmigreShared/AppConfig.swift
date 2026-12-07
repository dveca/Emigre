// Role: The whole config.json as one value: one property per section.

import Foundation

// One property per handler section.
public struct AppConfig {
	public var zoom = ZoomConfig()
	public var hotkeys = HotkeyConfig()
	public var finder = FinderConfig()
	// Only Emigre.app draws with it.
	public var theme = ThemeConfig()

	public init() {}

	public var summary: String {
		"zoom: \(zoom.summary)\nhotkeys: \(hotkeys.summary)\nfinder: \(finder.summary)\ntheme: \(theme.summary)"
	}
}

private func section(_ root: [String: Any], _ name: String) throws -> [String: Any]? {
	guard let value = root[name], !(value is NSNull) else { return nil }
	guard let object = value as? [String: Any] else {
		throw ConfigError(reason: "\(name) must be an object")
	}
	return object
}

// The whole file is accepted or rejected. Nothing is clamped or partly applied.
public func parseConfig(_ data: Data) throws -> (config: AppConfig, warnings: [String]) {
	guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
		throw ConfigError(reason: "malformed JSON or not an object")
	}
	var config = AppConfig()
	var warnings: [String] = []
	warnUnknownKeys(root, known: ["version", "zoom", "hotkeys", "finder", "theme"], in: "", &warnings)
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
	if let value = root["theme"], !(value is NSNull) {
		config.theme = ThemeConfig.parse(value, &warnings)
	}
	return (config, warnings)
}

public func loadConfigFile() throws -> (config: AppConfig, warnings: [String]) {
	try parseConfig(readConfigData())
}

private func jsonLiteral(_ value: Any) -> String {
	let data = try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
	return String(decoding: data, as: UTF8.self)
}

// Default file text. Values found in a legacy WinZoom config replace the defaults.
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
	\(FinderConfig.fileDefaults)
	}

	"""
}
