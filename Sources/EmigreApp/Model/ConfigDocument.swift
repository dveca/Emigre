// Role: The editable model of config.json: an ordered JSON tree plus validation,
//	atomic saving and the theme accessors. Every pane edits this object.

import EmigreShared
import Foundation
import SwiftUI

// The identity of the file on disk, as the daemon's ConfigWatcher sees it.
struct FileSignature: Equatable {
	let values: [Int64]

	/// Reads the identity of config.json the way the daemon does. A save by another
	/// program changes at least one of these numbers.
	/// - Returns: The fingerprint, or nil if the file does not exist.
	static func current() -> FileSignature? {
		var info = stat()
		guard stat(configPath, &info) == 0 else { return nil }
		return FileSignature(values: [
			Int64(info.st_dev), Int64(bitPattern: UInt64(info.st_ino)), Int64(info.st_size),
			Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec),
			Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)])
	}
}

enum ApplyState: Equatable {
	case none
	case waiting
	case applied(warnings: Int)
	case rejected(String)
	case daemonOff
	case noAnswer
}

struct Validation: Equatable {
	var errors: [String] = []
	var warnings: [String] = []
	// shortcutID -> the names of the enabled hotkeys that share it (2 or more).
	var conflicts: [String: [String]] = [:]
}

// A hotkey as the editor shows it: defaults filled in.
struct HotkeyValue: Equatable {
	var enabled: Bool
	var keyCode: Int
	var modifiers: [String]

	/// The key used to detect two hotkeys that collide.
	/// - Returns: The key code and modifiers as text, or nil if a modifier name is invalid.
	var shortcutID: String? {
		guard let flags = try? parseModifiers(modifiers, "") else { return nil }
		return Hotkey(keyCode: Int64(keyCode), modifiers: flags).shortcutID
	}
}

struct CustomHotkeyValue: Equatable {
	var name: String
	var key: HotkeyValue
	var command: String
}

// config.json as an ordered JSON tree. Editors change only the paths they own,
// so unknown keys, key order and layout survive. Nothing is written until Save.
@MainActor
final class ConfigDocument: ObservableObject {
	@Published var root: JSONNode = .object([], inline: false) {
		didSet { revalidate() }
	}
	@Published private(set) var saved: JSONNode = .object([], inline: false)
	@Published private(set) var loadError: String?
	@Published private(set) var fileMissing = false
	@Published private(set) var externalChange = false
	@Published private(set) var validation = Validation()
	@Published private(set) var saveError: String?
	@Published var applyState: ApplyState = .none
	// Follows the unsaved document, so a theme change shows at once.
	@Published private(set) var theme = Theme.standard
	private var diskSignature: FileSignature?

	/// true when there are edits that are not saved.
	var isDirty: Bool {
		root != saved
	}

	/// false when the file could not be parsed, so a pane never overwrites a broken file.
	var canEdit: Bool {
		loadError == nil
	}

	/// true when there is something to write and the document is valid.
	var canSave: Bool {
		canEdit && (isDirty || fileMissing) && validation.errors.isEmpty
	}

	// MARK: Loading and saving

	/// Reads config.json into the document, discarding edits. A missing file starts
	/// from the defaults and stays unwritten until Save; an unparsable file locks editing.
	func load() {
		applyState = .none
		saveError = nil
		externalChange = false
		let signature = FileSignature.current()
		guard signature != nil else {
			// No file yet: start from the defaults EmigreDaemon would write.
			fileMissing = true
			loadError = nil
			let defaults = (try? JSONNode.parse(Data(initialConfigText().utf8))) ?? .object([], inline: false)
			saved = defaults
			root = defaults
			diskSignature = nil
			return
		}
		fileMissing = false
		do {
			let node = try JSONNode.parse(try readConfigData())
			guard node.members != nil else {
				throw JSONParseError(description: "the top level is not an object")
			}
			loadError = nil
			saved = node
			root = node
		} catch {
			let reason = (error as? ConfigError)?.reason ?? "\(error)"
			loadError = "config.json cannot be edited here: \(reason). Fix it in a text editor, then Reload."
			saved = .object([], inline: false)
			root = saved
		}
		diskSignature = signature
	}

	/// Called when the app becomes active. An unedited document follows the file;
	/// an edited one flags a conflict instead of losing either side.
	func checkDisk() {
		let signature = FileSignature.current()
		guard signature != diskSignature else { return }
		if isDirty {
			externalChange = true
		} else {
			load()
		}
	}

	/// Throws away unsaved edits.
	func revert() {
		root = saved
		saveError = nil
	}

	/// Marks the current state as saved without writing, for example before reloading.
	func discardChanges() {
		saved = root
	}

	/// Writes the document to disk.
	/// - Parameter force: true to overwrite even if another program changed the file.
	/// - Returns: The time of the write, or nil if nothing was written (see saveError and externalChange).
	func save(force: Bool = false) -> Date? {
		guard canEdit, validation.errors.isEmpty else { return nil }
		if !force && FileSignature.current() != diskSignature {
			externalChange = true
			return nil
		}
		do {
			try writeAtomically(root.serialized())
			saved = root
			diskSignature = FileSignature.current()
			fileMissing = false
			externalChange = false
			saveError = nil
			return Date()
		} catch {
			saveError = "Could not save \(configPath): \(error.localizedDescription)"
			return nil
		}
	}

	/// Writes through a temporary file and a rename, so the daemon and the Finder
	/// extension never read a half-written file. A symlinked config.json stays a
	/// symlink and its target is replaced; the permissions are kept.
	/// - Parameter text: The full file text.
	/// - Throws: A Cocoa or POSIX error if the write or rename fails.
	private func writeAtomically(_ text: String) throws {
		var target = configPath
		if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: configPath) {
			target = destination.hasPrefix("/") ? destination
				: (configDirectory as NSString).appendingPathComponent(destination)
		}
		let folder = (target as NSString).deletingLastPathComponent
		try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
		var mode: mode_t = 0o644
		var info = stat()
		if stat(target, &info) == 0 {
			mode = info.st_mode & 0o777
		}
		let temporary = folder + "/.config.json.emigre-" + UUID().uuidString
		guard FileManager.default.createFile(atPath: temporary, contents: Data(text.utf8),
			attributes: [.posixPermissions: Int(mode)]) else {
			throw CocoaError(.fileWriteUnknown)
		}
		if rename(temporary, target) != 0 {
			let code = errno
			unlink(temporary)
			throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
		}
	}

	// MARK: Validation (the daemon's own parser, plus shortcut conflicts)

	/// Re-checks the whole document with the daemon's own parser and looks for
	/// shortcut conflicts, so Save is refused for anything the daemon would reject.
	/// Also refreshes the theme so color edits show at once.
	private func revalidate() {
		var result = Validation()
		let text = root.serialized()
		if text.utf8.count > maxConfigBytes {
			result.errors.append("The file would be larger than 64 KB, which EmigreDaemon refuses.")
		}
		do {
			let parsed = try parseConfig(Data(text.utf8))
			for warning in parsed.warnings {
				// A skipped custom hotkey would silently do nothing, so it blocks saving.
				if warning.hasSuffix("entry skipped") {
					result.errors.append(warning)
				} else {
					result.warnings.append(warning)
				}
			}
		} catch {
			result.errors.append((error as? ConfigError)?.reason ?? error.localizedDescription)
		}
		var names: [String: [String]] = [:]
		for action in HotkeyAction.allCases {
			let key = builtinHotkey(action)
			if key.enabled, let id = key.shortcutID {
				names[id, default: []].append(HotkeyInfo.title(action))
			}
		}
		for index in 0..<customCount {
			let entry = custom(index)
			if entry.key.enabled, let id = entry.key.shortcutID {
				names[id, default: []].append("\"\(entry.name)\"")
			}
			if entry.name.trimmingCharacters(in: .whitespaces).isEmpty {
				result.errors.append("Custom hotkey \(index + 1) needs a name.")
			}
			if entry.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				result.errors.append("Custom hotkey \"\(entry.name)\" needs a command.")
			}
		}
		result.conflicts = names.filter { $0.value.count > 1 }
		for list in result.conflicts.values.sorted(by: { $0.joined() < $1.joined() }) {
			result.errors.append("\(list.joined(separator: " and ")) use the same shortcut.")
		}
		// Duplicates found twice (by the parser and here) are shown once.
		var seen = Set<String>()
		result.errors = result.errors.filter { seen.insert($0).inserted }
		validation = result
		let next = Theme(themeConfig)
		if next != theme {
			theme = next
		}
	}

	/// Describes a shortcut conflict for the UI.
	///
	/// - Parameter key: A hotkey as edited.
	/// - Returns: A message naming the other hotkeys that use the same shortcut, or nil if none.
	func conflict(for key: HotkeyValue) -> String? {
		guard key.enabled, let id = key.shortcutID, let list = validation.conflicts[id] else { return nil }
		return "Also used by " + list.joined(separator: ", ")
	}

	// MARK: Generic access

	/// Writes a value at a path. A key the file did not have is left out again when
	/// it is set back to its default, so toggling twice leaves the document clean.
	/// - Parameters:
	///   - path: Where to write.
	///   - value: The new value.
	///   - defaultValue: The value that means "not written", if any.
	func write(_ path: JSONPath, _ value: JSONNode, defaultValue: JSONNode? = nil) {
		if let defaultValue = defaultValue, value == defaultValue, saved[path] == nil {
			root[path] = nil
			pruneEmptyObjects(path)
			return
		}
		if root[path] == value { return }
		// Same number, different spelling (12 vs 12.0): keep the file's spelling.
		if case .number = value, let old = root[path]?.doubleValue, old == value.doubleValue { return }
		root[path] = value
	}

	/// Removes objects that only exist because an editor created them and are now empty.
	/// - Parameter path: The path whose parents to clean up.
	private func pruneEmptyObjects(_ path: JSONPath) {
		var parent = Array(path.dropLast())
		while !parent.isEmpty, saved[parent] == nil, root[parent]?.members?.isEmpty == true {
			root[parent] = nil
			parent.removeLast()
		}
	}

	/// Reads a boolean setting.
	///
	/// - Parameters:
	///   - path: Where to read.
	///   - fallback: The value when the key is absent.
	/// - Returns: The stored boolean or the fallback.
	func bool(_ path: JSONPath, _ fallback: Bool) -> Bool {
		root[path]?.boolValue ?? fallback
	}

	/// Makes a binding for a boolean setting.
	///
	/// - Parameters:
	///   - path: Where the value lives.
	///   - fallback: Supplies the default, which may depend on other settings.
	/// - Returns: A binding for a switch.
	func boolBinding(_ path: JSONPath, _ fallback: @escaping () -> Bool) -> Binding<Bool> {
		Binding(
			get: { self.root[path]?.boolValue ?? fallback() },
			set: { self.write(path, .bool($0), defaultValue: .bool(fallback())) })
	}

	/// Makes a binding for a whole-number setting.
	///
	/// - Parameters:
	///   - path: Where the value lives.
	///   - fallback: The default.
	///   - range: Written values are clamped to it.
	/// - Returns: A binding for a stepper or field.
	func intBinding(_ path: JSONPath, _ fallback: Int, in range: ClosedRange<Int>) -> Binding<Int> {
		Binding(
			get: { self.root[path]?.intValue ?? fallback },
			set: { self.write(path, .int(min(max($0, range.lowerBound), range.upperBound)), defaultValue: .int(fallback)) })
	}

	/// Makes a binding for a decimal setting.
	///
	/// - Parameters:
	///   - path: Where the value lives.
	///   - fallback: The default.
	///   - range: Written values are clamped to it.
	/// - Returns: A binding for a slider or field.
	func doubleBinding(_ path: JSONPath, _ fallback: Double, in range: ClosedRange<Double>) -> Binding<Double> {
		Binding(
			get: { self.root[path]?.doubleValue ?? fallback },
			set: {
				self.write(path, .double(min(max($0, range.lowerBound), range.upperBound)),
					defaultValue: .double(fallback))
			})
	}

	/// Makes a binding for a text setting.
	///
	/// - Parameters:
	///   - path: Where the value lives.
	///   - fallback: The default.
	/// - Returns: A binding for a text field.
	func stringBinding(_ path: JSONPath, _ fallback: String) -> Binding<String> {
		Binding(
			get: { self.root[path]?.stringValue ?? fallback },
			set: { self.write(path, .string($0), defaultValue: .string(fallback)) })
	}

	/// Replaces an array, keeping its one-line layout while it still fits.
	/// - Parameters:
	///   - path: Where the array lives.
	///   - items: The new items.
	///   - defaultValue: The items that mean "not written", if any.
	func setArray(_ path: JSONPath, _ items: [JSONNode], defaultValue: [JSONNode]? = nil) {
		var inline: Bool? = nil
		if case .array(_, let flag)? = root[path] {
			inline = flag
		}
		var node = JSONNode.array(items, inline: inline)
		if inline == true && JSONNode.object([JSONMember("k", node)], inline: true).serialized().count > 96 {
			node = .array(items, inline: nil)
		}
		if let defaultValue = defaultValue, items == defaultValue, saved[path] == nil {
			root[path] = nil
			pruneEmptyObjects(path)
			return
		}
		if root[path]?.arrayValue == items { return }
		root[path] = node
	}

	// MARK: Zoom

	/// The apps where scroll zoom is off (REAPER by default), as written or defaulted.
	var excludedBundleIDs: [String] {
		root[["zoom", "excludedBundleIDs"]]?.stringArray ?? ZoomConfig.defaultExcludedBundleIDs
	}

	/// Stores the apps where scroll zoom is off.
	///
	/// - Parameter ids: The bundle identifiers to exclude.
	func setExcludedBundleIDs(_ ids: [String]) {
		setArray(["zoom", "excludedBundleIDs"], ids.map { .string($0) },
			defaultValue: ZoomConfig.defaultExcludedBundleIDs.map { .string($0) })
	}

	// MARK: Hotkeys

	/// Reads a built-in hotkey as the editor shows it.
	///
	/// - Parameter action: A built-in action.
	/// - Returns: Its shortcut, with defaults filled in for missing keys.
	func builtinHotkey(_ action: HotkeyAction) -> HotkeyValue {
		let fallback = HotkeyConfig.defaults[action]!
		let path: JSONPath = ["hotkeys", .key(action.rawValue)]
		guard let entry = root[path], entry.members != nil else {
			return HotkeyValue(enabled: fallback.enabled, keyCode: Int(fallback.keyCode),
				modifiers: fallback.modifierNames)
		}
		// Written out without "enabled" means on.
		return HotkeyValue(
			enabled: entry[["enabled"]]?.boolValue ?? true,
			keyCode: entry[["keyCode"]]?.intValue ?? Int(fallback.keyCode),
			modifiers: entry[["modifiers"]]?.stringArray ?? fallback.modifierNames)
	}

	/// Writes a built-in shortcut, leaving it out of the file while it equals the default.
	/// - Parameters:
	///   - action: The built-in action.
	///   - value: The shortcut as edited.
	func setBuiltinHotkey(_ action: HotkeyAction, _ value: HotkeyValue) {
		let path: JSONPath = ["hotkeys", .key(action.rawValue)]
		let fallback = HotkeyConfig.defaults[action]!
		let defaultValue = HotkeyValue(enabled: fallback.enabled, keyCode: Int(fallback.keyCode),
			modifiers: fallback.modifierNames)
		if value == defaultValue && saved[path] == nil {
			root[path] = nil
			pruneEmptyObjects(path)
			return
		}
		if root[path]?.members == nil {
			root[path] = .object([
				JSONMember("enabled", .bool(value.enabled)),
				JSONMember("keyCode", .int(value.keyCode)),
				JSONMember("modifiers", .strings(value.modifiers))
			])
			return
		}
		write(path + ["enabled"], .bool(value.enabled))
		write(path + ["keyCode"], .int(value.keyCode))
		if root[path + ["modifiers"]]?.stringArray != value.modifiers {
			setArray(path + ["modifiers"], value.modifiers.map { .string($0) })
		}
	}

	private let customPath: JSONPath = ["hotkeys", "custom"]

	/// The number of custom hotkeys.
	var customCount: Int {
		root[customPath]?.arrayValue?.count ?? 0
	}

	/// Reads one custom hotkey as the editor shows it.
	///
	/// - Parameter index: Position in the custom list.
	/// - Returns: The custom hotkey, with defaults filled in.
	func custom(_ index: Int) -> CustomHotkeyValue {
		let entry = root[customPath + [.index(index)]]
		return CustomHotkeyValue(
			name: entry?[["name"]]?.stringValue ?? "",
			key: HotkeyValue(
				enabled: entry?[["enabled"]]?.boolValue ?? true,
				keyCode: entry?[["keyCode"]]?.intValue ?? 0,
				modifiers: entry?[["modifiers"]]?.stringArray ?? ["control", "option", "command"]),
			command: entry?[["command"]]?.stringValue ?? "")
	}

	/// Writes one edited custom hotkey.
	///
	/// - Parameters:
	///   - index: Position in the custom list; ignored if it is not an object.
	///   - value: The edited hotkey.
	func setCustom(_ index: Int, _ value: CustomHotkeyValue) {
		let path = customPath + [.index(index)]
		guard root[path]?.members != nil else { return }
		write(path + ["name"], .string(value.name))
		write(path + ["enabled"], .bool(value.key.enabled))
		write(path + ["keyCode"], .int(value.key.keyCode))
		if root[path + ["modifiers"]]?.stringArray != value.key.modifiers {
			setArray(path + ["modifiers"], value.key.modifiers.map { .string($0) })
		}
		write(path + ["command"], .string(value.command))
	}

	/// Reads the raw custom hotkey list.
	///
	/// - Returns: The raw custom hotkey nodes.
	private func customNodes() -> [JSONNode] {
		root[customPath]?.arrayValue ?? []
	}

	/// Stores the list, dropping the key again if it was never in the file and is empty.
	/// - Parameter nodes: The custom hotkey nodes.
	private func setCustomNodes(_ nodes: [JSONNode]) {
		if nodes.isEmpty && saved[customPath] == nil {
			root[customPath] = nil
			pruneEmptyObjects(customPath)
			return
		}
		setArray(customPath, nodes)
	}

	/// Adds a custom hotkey. A new entry takes the first free Ctrl+Opt+Cmd letter, so
	/// it never collides with an existing shortcut.
	func addCustom() {
		var used = Set<String>()
		for action in HotkeyAction.allCases where builtinHotkey(action).enabled {
			used.insert(builtinHotkey(action).shortcutID ?? "")
		}
		for index in 0..<customCount where custom(index).key.enabled {
			used.insert(custom(index).key.shortcutID ?? "")
		}
		let modifiers = ["control", "option", "command"]
		let letters = [0, 11, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 15, 32, 9, 13, 7, 16, 6]
		let keyCode = letters.first {
			!used.contains(HotkeyValue(enabled: true, keyCode: $0, modifiers: modifiers).shortcutID ?? "")
		} ?? 0
		let entry = JSONNode.object([
			JSONMember("name", .string("New Command")),
			JSONMember("enabled", .bool(true)),
			JSONMember("keyCode", .int(keyCode)),
			JSONMember("modifiers", .strings(modifiers)),
			JSONMember("command", .string(""))
		], inline: false)
		setCustomNodes(customNodes() + [entry])
	}

	/// Deletes a custom hotkey.
	///
	/// - Parameter index: The entry to delete.
	func removeCustom(_ index: Int) {
		var nodes = customNodes()
		guard nodes.indices.contains(index) else { return }
		nodes.remove(at: index)
		setCustomNodes(nodes)
	}

	/// Copies an entry just below the original, switched off so the copy does not
	/// collide with it.
	/// - Parameter index: The entry to copy.
	func duplicateCustom(_ index: Int) {
		var nodes = customNodes()
		guard nodes.indices.contains(index) else { return }
		var copy = nodes[index]
		// Off, so the copy does not collide with the original.
		copy[["enabled"]] = .bool(false)
		if let name = copy[["name"]]?.stringValue {
			copy[["name"]] = .string(name + " copy")
		}
		nodes.insert(copy, at: index + 1)
		setCustomNodes(nodes)
	}

	/// Moves a custom hotkey up or down.
	///
	/// - Parameters:
	///   - index: The entry to move.
	///   - offset: How many places up (negative) or down.
	func moveCustom(_ index: Int, by offset: Int) {
		var nodes = customNodes()
		let target = index + offset
		guard nodes.indices.contains(index), nodes.indices.contains(target) else { return }
		nodes.swapAt(index, target)
		setCustomNodes(nodes)
	}

	// MARK: Finder menu

	/// The default for Paste as Link and New Link when they are not written out.
	var finderLinksDefault: Bool {
		bool(["finder", "links"], true)
	}

	/// The file types offered in the New File menu.
	var newFileTypes: [NewFileType] {
		guard let names = root[["finder", "newFile", "types"]]?.stringArray else { return NewFileType.defaultTypes }
		return names.compactMap(NewFileType.init(rawValue:))
	}

	/// Stores the New File types.
	///
	/// - Parameter types: The types to offer, in menu order.
	func setNewFileTypes(_ types: [NewFileType]) {
		setArray(["finder", "newFile", "types"], types.map { .string($0.rawValue) },
			defaultValue: NewFileType.defaultTypes.map { .string($0.rawValue) })
	}

	private let appsPath: JSONPath = ["finder", "openHere", "apps"]

	/// Shorthand strings or { "label", "app" } objects, in menu order.
	var openApps: [JSONNode] {
		root[appsPath]?.arrayValue ?? OpenApp.allCases.map { .string($0.rawValue) }
	}

	/// Stores the Open Here entries.
	///
	/// - Parameter nodes: The Open Here entries, in menu order.
	func setOpenApps(_ nodes: [JSONNode]) {
		setArray(appsPath, nodes, defaultValue: OpenApp.allCases.map { .string($0.rawValue) })
	}

	// MARK: Theme

	private let themePath: JSONPath = ["theme"]

	/// The theme section as Emigre.app reads it, using the same rules as ThemeConfig.parse.
	var themeConfig: ThemeConfig {
		var config = ThemeConfig()
		guard let node = root[themePath], node.members != nil else { return config }
		if let name = node[["preset"]]?.stringValue, ThemeConfig.presetNames.contains(name) {
			config.preset = name
		}
		for key in ThemeConfig.tokenKeys {
			if let text = node[[.key(key)]]?.stringValue, let hex = ThemeConfig.normalizedHex(text) {
				config.tokens[key] = hex
			}
		}
		return config
	}

	/// The name of the selected preset.
	var themePreset: String {
		themeConfig.preset
	}

	/// Writes the preset and its colors. Picking the default again in a file that had
	/// no theme section leaves the file without one.
	/// - Parameter name: A preset name.
	func selectThemePreset(_ name: String) {
		if name == ThemeConfig.defaultPreset && saved[themePath] == nil {
			root[themePath] = nil
			return
		}
		let node = ThemeConfig.node(selecting: name, in: root[themePath])
		if root[themePath] != node {
			root[themePath] = node
		}
	}

	/// Reads the color for a theme token.
	///
	/// - Parameter key: A color token.
	/// - Returns: The color drawn for it: the file's value, the preset's, or the system's.
	func themeHex(_ key: String) -> String {
		themeConfig.value(key) ?? Theme.systemHex(key)
	}

	/// Makes a binding for a theme color.
	///
	/// - Parameter key: A color token.
	/// - Returns: A binding for a hex field. Editing writes the whole preset first, so the file lists every color.
	func themeHexBinding(_ key: String) -> Binding<String> {
		Binding(
			get: { self.themeHex(key) },
			set: { value in
				guard let hex = ThemeConfig.normalizedHex(value), hex != self.themeHex(key) else { return }
				if self.root[self.themePath]?.members == nil {
					self.root[self.themePath] = ThemeConfig.node(selecting: self.themePreset, in: nil)
				}
				self.write(self.themePath + [.key(key)], .string(hex))
			})
	}

	/// The tokens whose value differs from the preset's.
	var customizedThemeKeys: [String] {
		let config = themeConfig
		let preset = ThemeConfig.presetTokens(config.preset)
		return ThemeConfig.tokenKeys.filter { config.tokens[$0] != nil && config.tokens[$0] != preset[$0] }
	}
}
