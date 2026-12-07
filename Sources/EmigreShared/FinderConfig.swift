// Role: The finder section of config.json: file types, Open Here targets, options.

import AppKit

public enum NewFileType: String, CaseIterable, Codable {
	case txt, md, rtf, sh, lua, swift, docx, zip

	// The New File submenu when finder.newFile.types is not written out. zip is
	// offered only when the file lists it; docx only while Word is installed.
	public static let defaultTypes: [NewFileType] = [.txt, .md, .rtf, .sh, .lua, .swift, .docx]

	/// False for a type whose menu item would be pointless on this Mac (docx without Word).
	public var isAvailable: Bool {
		self != .docx || isMicrosoftWordInstalled()
	}

	/// The menu text for this file type.
	public var title: String {
		switch self {
		case .txt: return "Plain Text (.txt)"
		case .md: return "Markdown (.md)"
		case .rtf: return "Rich Text (.rtf)"
		case .sh: return "Shell Script (.sh)"
		case .lua: return "Lua Script (.lua)"
		case .swift: return "Swift Script (.swift)"
		case .docx: return "Word Document (.docx)"
		case .zip: return "Empty ZIP Archive (.zip)"
		}
	}
}

public let microsoftWordBundleID = "com.microsoft.Word"

/// Tells whether Word is installed.
///
/// - Returns: true if Word is in /Applications or registered with Launch Services.
public func isMicrosoftWordInstalled() -> Bool {
	FileManager.default.fileExists(atPath: "/Applications/Microsoft Word.app")
		|| NSWorkspace.shared.urlForApplication(withBundleIdentifier: microsoftWordBundleID) != nil
}

// Apps that can open a folder.
public enum OpenApp: String, CaseIterable, Codable {
	case terminal, vscode, xcode

	/// Gives the bundle ID of the app for this entry.
	///
	/// - Parameter terminal: The bundle ID the user chose for their terminal.
	/// - Returns: The bundle ID of the app that opens a folder for this entry.
	public func bundleID(terminal: String) -> String {
		switch self {
		case .terminal: return terminal
		case .vscode: return "com.microsoft.VSCode"
		case .xcode: return "com.apple.dt.Xcode"
		}
	}
}

// A user-defined Open Here entry. "app" is a name, bundle identifier or .app path.
public struct CustomApp: Codable, Equatable {
	public var label: String
	public var app: String

	/// Creates a custom Open Here entry.
	///
	/// - Parameters:
	///   - label: The menu text.
	///   - app: A name, bundle identifier or .app path.
	public init(label: String, app: String) {
		self.label = label
		self.app = app
	}

	/// Finds the app. A path is checked directly; a bare name is looked up in the
	/// standard Applications folders, then as a bundle identifier.
	/// - Returns: The app's location, or nil if it is not installed.
	public func applicationURL() -> URL? {
		let path = (app as NSString).expandingTildeInPath
		if app.hasPrefix("/") || app.hasPrefix("~/") {
			// "~" would be the container inside the sandbox.
			let full = app.hasPrefix("~/") ? realHomeDirectory() + app.dropFirst() : path
			return full.hasSuffix(".app") && FileManager.default.fileExists(atPath: full)
				? URL(fileURLWithPath: full, isDirectory: true) : nil
		}
		let name = app.hasSuffix(".app") ? app : app + ".app"
		for folder in ["/Applications", "/Applications/Utilities", "/System/Applications",
			"/System/Applications/Utilities", realHomeDirectory() + "/Applications"] {
			let full = folder + "/" + name
			if FileManager.default.fileExists(atPath: full) {
				return URL(fileURLWithPath: full, isDirectory: true)
			}
		}
		return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)
	}
}

public enum OpenEntry: Equatable {
	case builtin(OpenApp)
	case custom(CustomApp)

	/// A short description for the log, marking custom apps that are missing.
	var summary: String {
		switch self {
		case .builtin(let app): return app.rawValue
		case .custom(let custom):
			let missing = custom.applicationURL() == nil ? " (not installed)" : ""
			return "\"\(custom.label)\" -> \(custom.app)\(missing)"
		}
	}
}

// The "finder" section of config.json. Every key is optional.
public struct FinderConfig {
	public var enabled = true
	public var newFileEnabled = true
	public var newFileTypes = NewFileType.defaultTypes
	public var renameAfterCreate = true
	public var executableScripts = true
	public var openHereEnabled = true
	public var terminalBundleID = "com.apple.Terminal"
	public var openApps = OpenApp.allCases.map(OpenEntry.builtin)
	// Open Here on a right-click inside ~/Desktop. Off: the Desktop is rarely
	// where a terminal or an editor should start.
	public var openHereShowOnDesktop = false
	public var copyPath = true
	public var pasteAsFile = true
	// The default for pasteLinks and newLink when they are not written out.
	public var links = true
	// "Paste as Symlink" and "Paste as Alias" (shown when files are copied).
	public var pasteLinks = true
	// The "New Link" submenu.
	public var newLink = true
	public var toggleHiddenFiles = true

	/// Creates a configuration with every option at its default.
	public init() {}

	// As written to a new config file.
	public static let fileDefaults = """
		"finder": {
			"enabled": true,
			"newFile": { "enabled": true, "types": ["txt", "md", "rtf", "sh", "lua", "swift", "docx"], "renameAfterCreate": true, "executableScripts": true },
			"openHere": { "enabled": true, "terminalBundleID": "com.apple.Terminal", "apps": ["terminal", "vscode", "xcode"], "showOnDesktop": false },
			"copyPath": true,
			"pasteAsFile": true,
			"links": true,
			"toggleHiddenFiles": true
		}
	"""

	/// One line describing every option, for the daemon log.
	public var summary: String {
		"enabled=\(enabled) newFile=\(newFileEnabled ? newFileTypes.map { $0.rawValue }.joined(separator: ",") : "off")"
			+ " renameAfterCreate=\(renameAfterCreate) executableScripts=\(executableScripts)"
			+ " openHere=\(openHereEnabled ? openApps.map { $0.summary }.joined(separator: ", ") : "off")"
			+ " showOnDesktop=\(openHereShowOnDesktop)"
			+ " terminal=\(terminalBundleID) copyPath=\(copyPath) pasteAsFile=\(pasteAsFile)"
			+ " pasteLinks=\(pasteLinks) newLink=\(newLink) toggleHiddenFiles=\(toggleHiddenFiles)"
	}

	// A shorthand string or a { "label", "app" } object.
	private enum Entry: Decodable {
		case name(String)
		case custom(CustomApp)

		/// Decodes either a shorthand string or a { "label", "app" } object.
		/// - Parameter decoder: The decoder positioned at the entry.
		/// - Throws: A decoding error if the entry is neither.
		init(from decoder: Decoder) throws {
			if let name = try? decoder.singleValueContainer().decode(String.self) {
				self = .name(name)
			} else {
				self = .custom(try CustomApp(from: decoder))
			}
		}
	}

	private struct Raw: Decodable {
		struct NewFile: Decodable {
			var enabled: Bool?
			var types: [String]?
			var renameAfterCreate: Bool?
			var executableScripts: Bool?
		}
		struct OpenHere: Decodable {
			var enabled: Bool?
			var terminalBundleID: String?
			var apps: [Entry]?
			var showOnDesktop: Bool?
		}
		var enabled: Bool?
		var newFile: NewFile?
		var openHere: OpenHere?
		var copyPath: Bool?
		var pasteAsFile: Bool?
		var links: Bool?
		var pasteLinks: Bool?
		var newLink: Bool?
		var toggleHiddenFiles: Bool?
	}

	/// Converts names to enum cases.
	/// - Parameters:
	///   - names: The strings from the file.
	///   - field: The key path, for the error message.
	/// - Returns: One case per name.
	/// - Throws: ConfigError for a name that is not a case.
	private static func values<T: RawRepresentable>(_ names: [String], _ field: String) throws -> [T] where T.RawValue == String {
		try names.map { name in
			guard let value = T(rawValue: name) else {
				throw ConfigError(reason: "\(field): unknown entry \"\(name)\"")
			}
			return value
		}
	}

	/// Validates the finder section. Unknown keys only warn; a wrong type or an
	/// unknown entry rejects the whole file.
	/// - Parameters:
	///   - object: The section's JSON object.
	///   - warnings: Receives non-fatal messages.
	/// - Returns: The configuration, with defaults for absent keys.
	/// - Throws: ConfigError for an invalid value.
	public static func parse(_ object: [String: Any], _ warnings: inout [String]) throws -> FinderConfig {
		warnUnknownKeys(object, known: ["enabled", "newFile", "openHere", "copyPath", "pasteAsFile", "links",
			"pasteLinks", "newLink", "toggleHiddenFiles"], in: "finder.", &warnings)
		if let nested = object["newFile"] as? [String: Any] {
			warnUnknownKeys(nested, known: ["enabled", "types", "renameAfterCreate", "executableScripts"],
				in: "finder.newFile.", &warnings)
		}
		if let nested = object["openHere"] as? [String: Any] {
			warnUnknownKeys(nested, known: ["enabled", "terminalBundleID", "apps", "showOnDesktop"], in: "finder.openHere.", &warnings)
		}
		let raw = try decodeSection(Raw.self, object, "finder")
		var config = FinderConfig()
		config.enabled = raw.enabled ?? config.enabled
		config.newFileEnabled = raw.newFile?.enabled ?? config.newFileEnabled
		if let types = raw.newFile?.types {
			config.newFileTypes = try values(types, "finder.newFile.types")
		}
		config.renameAfterCreate = raw.newFile?.renameAfterCreate ?? config.renameAfterCreate
		config.executableScripts = raw.newFile?.executableScripts ?? config.executableScripts
		config.openHereEnabled = raw.openHere?.enabled ?? config.openHereEnabled
		config.terminalBundleID = raw.openHere?.terminalBundleID ?? config.terminalBundleID
		config.openHereShowOnDesktop = raw.openHere?.showOnDesktop ?? config.openHereShowOnDesktop
		if let apps = raw.openHere?.apps {
			config.openApps = try apps.map { entry in
				switch entry {
				case .name(let name):
					let found: [OpenApp] = try values([name], "finder.openHere.apps")
					return .builtin(found[0])
				case .custom(let custom):
					guard !custom.label.isEmpty, !custom.app.isEmpty else {
						throw ConfigError(reason: "finder.openHere.apps: \"label\" and \"app\" must not be empty")
					}
					return .custom(custom)
				}
			}
			let objects = (object["openHere"] as? [String: Any])?["apps"] as? [Any] ?? []
			for case let entry as [String: Any] in objects {
				warnUnknownKeys(entry, known: ["label", "app"], in: "finder.openHere.apps[].", &warnings)
			}
		}
		config.copyPath = raw.copyPath ?? config.copyPath
		config.pasteAsFile = raw.pasteAsFile ?? config.pasteAsFile
		config.links = raw.links ?? config.links
		config.pasteLinks = raw.pasteLinks ?? config.links
		config.newLink = raw.newLink ?? config.links
		config.toggleHiddenFiles = raw.toggleHiddenFiles ?? config.toggleHiddenFiles
		return config
	}

	/// Reads only the finder section, for the sandboxed extension. A bad file gives
	/// nil so the extension keeps its previous menu.
	/// - Returns: The configuration, FinderConfig() if the section is absent, or nil if the file is unusable.
	public static func load() -> FinderConfig? {
		guard let data = try? readConfigData(),
			let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
		guard let value = root["finder"], !(value is NSNull) else { return FinderConfig() }
		var warnings: [String] = []
		guard let object = value as? [String: Any] else { return nil }
		return try? parse(object, &warnings)
	}
}
