// Role: Tests for the ordered JSON parser and the default config file.

import Foundation
import Testing
@testable import EmigreShared

/// Parses text, failing the test on a parse error.
/// - Parameter text: JSON text.
/// - Returns: The parsed tree.
/// - Throws: JSONParseError.
private func node(_ text: String) throws -> JSONNode {
	try JSONNode.parse(Data(text.utf8))
}

/// The file the daemon writes on first run is valid and survives a round trip.
@Test func defaultFileIsValidAndRoundTrips() throws {
	let text = initialConfigText()
	let result = try parseConfig(Data(text.utf8))
	#expect(result.warnings.isEmpty)
	#expect(result.config.zoom.enabled && result.config.finder.pasteLinks && result.config.finder.newLink)
	#expect(try node(text).serialized() == text)
}

/// The user's real config, if present, is written back byte for byte.
@Test func liveConfigRoundTrips() throws {
	let path = realHomeDirectory() + "/.config/emigre/config.json"
	guard let data = FileManager.default.contents(atPath: path) else { return }
	let text = String(decoding: data, as: UTF8.self)
	#expect(try JSONNode.parse(data).serialized() == text)
}

/// Key order, unknown keys and number spellings survive an edit.
@Test func keepsOrderUnknownKeysAndLiterals() throws {
	let text = "{\n\t\"zeta\": 1.50,\n\t\"alpha\": { \"x\": true, \"custom\": \"kept\" },\n\t\"list\": [1, 2]\n}\n"
	var root = try node(text)
	root[["alpha", "x"]] = .bool(false)
	#expect(root.serialized() == "{\n\t\"zeta\": 1.50,\n\t\"alpha\": { \"x\": false, \"custom\": \"kept\" },\n\t\"list\": [1, 2]\n}\n")
}

/// Writing through a missing path creates objects; assigning nil removes keys.
@Test func createsMissingObjectsAndRemovesKeys() throws {
	var root = try node("{\n\t\"version\": 1\n}\n")
	root[["finder", "newLink"]] = .bool(false)
	#expect(root[["finder", "newLink"]]?.boolValue == false)
	#expect(root.serialized() == "{\n\t\"version\": 1,\n\t\"finder\": { \"newLink\": false }\n}\n")
	root[["finder", "newLink"]] = nil
	#expect(root[["finder"]]?.members?.isEmpty == true)
}

/// String escapes and non-ASCII text round trip.
@Test func escapesAndUnicodeSurvive() throws {
	let text = "{ \"cmd\": \"say \\\"hi\\\"\\n\", \"name\": \"caf\\u00e9 \\ud83d\\ude00\" }"
	let root = try node(text)
	#expect(root[["name"]]?.stringValue == "caf\u{e9} \u{1F600}")
	#expect(try node(root.serialized()) == root)
}

/// Malformed JSON is rejected with an error.
@Test func rejectsInvalidJSON() {
	for text in ["{", "{\"a\": }", "[1,]", "{\"a\": 01}", "{\"a\": tru}", "{} x", "{\"a\": \"\u{1}\"}"] {
		#expect(throws: JSONParseError.self) { try node(text) }
	}
}

/// A hotkey entry without "enabled" is on; absent entries keep their defaults.
@Test func hotkeyEnabledDefaults() throws {
	let json = """
	{ "hotkeys": {
		"newTextFile": { "keyCode": 45, "modifiers": ["control", "option", "command"] },
		"custom": [ { "name": "x", "keyCode": 17, "modifiers": ["control", "option", "command"], "command": "true" } ]
	} }
	"""
	let result = try parseConfig(Data(json.utf8))
	#expect(result.config.hotkeys.bindings[.newTextFile]?.enabled == true)
	#expect(result.config.hotkeys.bindings[.openTerminalHere]?.enabled == false)
	#expect(result.config.hotkeys.bindings[.openSystemSettings]?.enabled == true)
	#expect(result.config.hotkeys.custom.first?.key.enabled == true)
	#expect(result.warnings.isEmpty)
}

/// pasteLinks and newLink follow the "links" flag unless set themselves.
@Test func linkFlagsDefaultToLinks() throws {
	let off = try parseConfig(Data("{ \"finder\": { \"links\": false } }".utf8)).config.finder
	#expect(off.pasteLinks == false && off.newLink == false)
	let split = try parseConfig(Data("{ \"finder\": { \"links\": false, \"newLink\": true } }".utf8)).config.finder
	#expect(split.pasteLinks == false && split.newLink == true)
	let none = try parseConfig(Data("{}".utf8)).config.finder
	#expect(none.pasteLinks && none.newLink)
}

/// Unknown keys produce warnings, not errors.
@Test func unknownKeysWarn() throws {
	let result = try parseConfig(Data("{ \"zoom\": { \"enabled\": false, \"future\": 1 } }".utf8))
	#expect(result.config.zoom.enabled == false)
	#expect(result.warnings == ["unknown key \"zoom.future\" ignored"])
}
