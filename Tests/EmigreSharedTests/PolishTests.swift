// Role: Tests for themes, hotkey conflicts and other config polish.

import AppKit
import Foundation
import Testing
@testable import EmigreShared

// A copy of a real user file: zoom, hotkeys with a custom entry, and a finder
// section with a custom Open Here app.
private let userFile = """
{
	"version": 1,
	"zoom": {
		"enabled": true,
		"pointsPerStep": 12,
		"debounceMs": 50,
		"idleResetMs": 200,
		"stepsPerNotch": 1,
		"directionMode": "physical",
		"invertDirection": false,
		"excludedBundleIDs": ["com.cockos.reaper"]
	},
	"hotkeys": {
		"openSystemSettings": { "enabled": true, "keyCode": 1, "modifiers": ["control", "option", "command"] },
		"quitAllApps": { "enabled": true, "keyCode": 12, "modifiers": ["control", "option", "command"] },
		"custom": [
			{
				"name": "New Terminal Window",
				"enabled": true,
				"keyCode": 17,
				"modifiers": ["control", "option", "command"],
				"command": "open -na Terminal"
			}
		]
	},
	"finder": {
		"openHere": {
			"apps": ["terminal", "vscode", "xcode", { "label": "Claude", "app": "Claude" }]
		}
	}
}

"""

/// Checks that adding a theme to a file keeps the file valid and warning-free.
/// - Parameters:
///   - text: A config file text.
///   - checkLayout: true to also check where the new keys land. Only the fixture
///     has a known layout; a live file may keep openHere on one line.
/// - Throws: If parsing or validation fails.
private func checkAddsThemeCleanly(_ text: String, checkLayout: Bool = true) throws {
	var root = try JSONNode.parse(Data(text.utf8))
	let before = try parseConfig(Data(text.utf8)).config
	root[["theme"]] = ThemeConfig.node(selecting: "One Dark", in: root[["theme"]])
	root[["finder", "openHere", "showOnDesktop"]] = .bool(true)
	let output = root.serialized()

	if let cut = text.range(of: "\t\"finder\"") {
		#expect(output.hasPrefix(String(text[..<cut.lowerBound])))
	}
	let parsed = try parseConfig(Data(output.utf8))
	#expect(parsed.warnings.isEmpty)
	let after = parsed.config
	#expect(after.zoom.summary == before.zoom.summary)
	#expect(after.hotkeys.summary == before.hotkeys.summary)
	#expect(after.finder.openApps == before.finder.openApps)
	#expect(after.finder.openHereShowOnDesktop)
	#expect(after.theme.preset == "One Dark")
	#expect(after.theme.tokens == ThemeConfig.presetTokens("One Dark"))
	// The new keys land inside the existing objects, in the file's own layout.
	guard checkLayout else { return }
	#expect(output.contains("\t\t\t\"showOnDesktop\": true\n"))
	#expect(output.contains("\t\"theme\": {\n\t\t\"preset\": \"One Dark\",\n"))
}

/// Theme and showOnDesktop leave the user's other settings untouched.
@Test func themeAndShowOnDesktopKeepUserSettings() throws {
	try checkAddsThemeCleanly(userFile)
	let path = realHomeDirectory() + "/.config/emigre/config.json"
	if let data = FileManager.default.contents(atPath: path) {
		try checkAddsThemeCleanly(String(decoding: data, as: UTF8.self), checkLayout: false)
	}
}

/// With no theme section the default preset is VS Code Dark.
@Test func missingThemeMeansVSCodeDark() throws {
	let config = try parseConfig(Data(userFile.utf8)).config
	#expect(config.theme.preset == "VS Code Dark")
	#expect(config.theme.value("windowBackground") == "#1E1E1E")
	#expect(config.theme.value("accentColor") == "#007ACC")
}

/// Bad theme values warn but never reject the file.
@Test func themeProblemsAreWarnings() throws {
	let json = """
	{ "theme": { "preset": "Neon", "accentColor": "blue", "cardBorder": "#12345", "primaryText": "#abcdef", "glow": 1 } }
	"""
	let result = try parseConfig(Data(json.utf8))
	#expect(result.config.theme.preset == ThemeConfig.defaultPreset)
	#expect(result.config.theme.tokens == ["primaryText": "#ABCDEF"])
	#expect(result.warnings.count == 4)
	let notObject = try parseConfig(Data("{ \"theme\": 3 }".utf8))
	#expect(notObject.warnings == ["theme must be an object; ignored"])
}

/// Selecting a preset keeps unknown keys; System writes no colors.
@Test func themeNodeKeepsUnknownKeysAndSystemHasNoColors() throws {
	let existing = try JSONNode.parse(Data("{ \"preset\": \"One Dark\", \"accentColor\": \"#FF0000\", \"note\": \"mine\" }".utf8))
	let system = ThemeConfig.node(selecting: ThemeConfig.systemPreset, in: existing)
	#expect(system.members?.map { $0.key } == ["preset", "note"])
	let solarized = ThemeConfig.node(selecting: "Solarized Dark", in: existing)
	#expect(solarized.members?.map { $0.key } == ["preset"] + ThemeConfig.tokenKeys + ["note"])
	#expect(solarized[["accentColor"]]?.stringValue == "#268BD2")
	for preset in ThemeConfig.presets where preset.name != ThemeConfig.systemPreset {
		#expect(Set(preset.tokens.keys) == Set(ThemeConfig.tokenKeys))
		#expect(preset.tokens.values.allSatisfy { ThemeConfig.normalizedHex($0) == $0 })
	}
}

/// Hex colors are normalized and split into channels correctly.
@Test func hexColors() {
	#expect(ThemeConfig.normalizedHex(" #1e1e1e ") == "#1E1E1E")
	#expect(ThemeConfig.normalizedHex("#1E1E1E80") == "#1E1E1E80")
	for bad in ["1E1E1E", "#1E1E1", "#GGGGGG", "#1E1E1E1", ""] {
		#expect(ThemeConfig.normalizedHex(bad) == nil)
	}
	let parts = ThemeConfig.components("#FF800040")!
	#expect(parts.red == 1 && parts.blue == 0 && abs(parts.green - 128.0 / 255) < 0.0001)
	#expect(abs(parts.alpha - 64.0 / 255) < 0.0001)
}

/// Copy Path quotes a path only when a shell would misread it.
@Test func copyPathQuotesOnlyWhenNeeded() {
	#expect(copyablePath("/Users/me/Code/Emigre") == "/Users/me/Code/Emigre")
	#expect(copyablePath("/Volumes/data-1/a_b.c+d@e,f:g") == "/Volumes/data-1/a_b.c+d@e,f:g")
	#expect(copyablePath("/Users/me/My Folder") == "'/Users/me/My Folder'")
	#expect(copyablePath("/tmp/it's") == "'/tmp/it'\\''s'")
	for special in ["$HOME", "a!b", "a&b", "a*b", "(a)", "[a]", "{a}", "a|b", "a;b", "a<b", "a?b", "#a",
		"~a", "a^b", "a\"b", "a\\b", "a`b", "a\tb", "a=b", "a%b"] {
		#expect(copyablePath("/x/" + special) == shellQuoted("/x/" + special))
	}
}

/// The default New File types omit zip and include Word.
@Test func newFileDefaultsSkipZipAndAddWord() throws {
	let config = FinderConfig()
	#expect(!config.newFileTypes.contains(.zip))
	#expect(config.newFileTypes.last == .docx)
	#expect(!config.openHereShowOnDesktop)
	let explicit = try parseConfig(Data("{ \"finder\": { \"newFile\": { \"types\": [\"txt\", \"zip\"] } } }".utf8))
	#expect(explicit.config.finder.newFileTypes == [.txt, .zip])
	let defaults = try parseConfig(Data(initialConfigText().utf8)).config.finder
	#expect(defaults.newFileTypes == NewFileType.defaultTypes)
}

/// hotkeys.enabled turns every hotkey off while keeping each setting.
@Test func hotkeysMasterSwitch() throws {
	let off = try parseConfig(Data("{ \"hotkeys\": { \"enabled\": false } }".utf8))
	#expect(!off.config.hotkeys.enabled && off.warnings.isEmpty)
	#expect(try parseConfig(Data("{}".utf8)).config.hotkeys.enabled)
	#expect(throws: ConfigError.self) {
		try parseConfig(Data("{ \"hotkeys\": { \"enabled\": 1 } }".utf8))
	}
}

/// The CRC-32 implementation matches the standard check value.
@Test func crc32MatchesTheStandardCheckValue() {
	#expect(ZipWriter.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
}

/// The blank Word document is a readable ZIP with the required parts.
@Test func blankDocxIsValid() throws {
	let data = MinimalDocx.data()
	let url = FileManager.default.temporaryDirectory.appendingPathComponent("emigre-test-\(UUID().uuidString).docx")
	try data.write(to: url)
	defer { try? FileManager.default.removeItem(at: url) }
	let unzip = Process()
	unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
	unzip.arguments = ["-tq", url.path]
	unzip.standardOutput = FileHandle.nullDevice
	try unzip.run()
	unzip.waitUntilExit()
	#expect(unzip.terminationStatus == 0)
	let document = try NSAttributedString(data: data,
		options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
	#expect(document.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
	#expect(initialContents(.docx) == data)
}
