// Role: Tests for the ordered JSON parser and the default config file.

import Foundation
import Testing
@testable import EmigreShared

private func node(_ text: String) throws -> JSONNode {
	try JSONNode.parse(Data(text.utf8))
}

// The file EmigreDaemon writes on first run is valid, has no warnings, and survives
// a round trip unchanged.
@Test func defaultFileIsValidAndRoundTrips() throws {
	let text = initialConfigText()
	let result = try parseConfig(Data(text.utf8))
	#expect(result.warnings.isEmpty)
	#expect(result.config.zoom.enabled && result.config.finder.pasteLinks && result.config.finder.newLink)
	#expect(try node(text).serialized() == text)
}

// The user's live file, if there is one, must also survive unchanged.
@Test func liveConfigRoundTrips() throws {
	let path = realHomeDirectory() + "/.config/emigre/config.json"
	guard let data = FileManager.default.contents(atPath: path) else { return }
	let text = String(decoding: data, as: UTF8.self)
	#expect(try JSONNode.parse(data).serialized() == text)
}

@Test func keepsOrderUnknownKeysAndLiterals() throws {
	let text = "{\n\t\"zeta\": 1.50,\n\t\"alpha\": { \"x\": true, \"custom\": \"kept\" },\n\t\"list\": [1, 2]\n}\n"
	var root = try node(text)
	root[["alpha", "x"]] = .bool(false)
	#expect(root.serialized() == "{\n\t\"zeta\": 1.50,\n\t\"alpha\": { \"x\": false, \"custom\": \"kept\" },\n\t\"list\": [1, 2]\n}\n")
}

@Test func createsMissingObjectsAndRemovesKeys() throws {
	var root = try node("{\n\t\"version\": 1\n}\n")
	root[["finder", "newLink"]] = .bool(false)
	#expect(root[["finder", "newLink"]]?.boolValue == false)
	#expect(root.serialized() == "{\n\t\"version\": 1,\n\t\"finder\": { \"newLink\": false }\n}\n")
	root[["finder", "newLink"]] = nil
	#expect(root[["finder"]]?.members?.isEmpty == true)
}

@Test func escapesAndUnicodeSurvive() throws {
	let text = "{ \"cmd\": \"say \\\"hi\\\"\\n\", \"name\": \"caf\\u00e9 \\ud83d\\ude00\" }"
	let root = try node(text)
	#expect(root[["name"]]?.stringValue == "caf\u{e9} \u{1F600}")
	#expect(try node(root.serialized()) == root)
}

@Test func rejectsInvalidJSON() {
	for text in ["{", "{\"a\": }", "[1,]", "{\"a\": 01}", "{\"a\": tru}", "{} x", "{\"a\": \"\u{1}\"}"] {
		#expect(throws: JSONParseError.self) { try node(text) }
	}
}

// Q2: a written-out built-in hotkey without "enabled" is on; an absent one keeps
// its default (the Finder hotkeys are off); custom "enabled" is optional.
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

// Q3: pasteLinks and newLink default to "links".
@Test func linkFlagsDefaultToLinks() throws {
	let off = try parseConfig(Data("{ \"finder\": { \"links\": false } }".utf8)).config.finder
	#expect(off.pasteLinks == false && off.newLink == false)
	let split = try parseConfig(Data("{ \"finder\": { \"links\": false, \"newLink\": true } }".utf8)).config.finder
	#expect(split.pasteLinks == false && split.newLink == true)
	let none = try parseConfig(Data("{}".utf8)).config.finder
	#expect(none.pasteLinks && none.newLink)
}

// Unknown keys stay warnings, as before 1.1.
@Test func unknownKeysWarn() throws {
	let result = try parseConfig(Data("{ \"zoom\": { \"enabled\": false, \"future\": 1 } }".utf8))
	#expect(result.config.zoom.enabled == false)
	#expect(result.warnings == ["unknown key \"zoom.future\" ignored"])
}
