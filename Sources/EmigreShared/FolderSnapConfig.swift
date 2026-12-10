// Role: The folderSnap section of config.json: sends an open Open or Save dialog
//	to the folder of a Finder window that is clicked or picked from a HUD.

import Foundation

/// The "folderSnap" section of config.json. Every key is optional, so a file
/// written before FolderSnap existed loads with the defaults below.
///
///	"folderSnap": { "enabled": true, "clickFinderWindowToJump": true,
///		"showFloatingHud": true, "excludedBundleIds": [] }
public struct FolderSnapConfig: Codable, Equatable {
	public var enabled = true
	// A click on a Finder window while a dialog is open snaps the dialog there.
	public var clickFinderWindowToJump = true
	// A small panel beside the dialog lists Finder windows and common folders.
	public var showFloatingHud = true
	// Apps whose dialogs are left alone.
	public var excludedBundleIds: [String] = []

	/// Creates a configuration with every option at its default.
	public init() {}

	/// The keys in the order they are written to a new config file.
	public static let keys = ["enabled", "clickFinderWindowToJump", "showFloatingHud", "excludedBundleIds"]

	/// As written to a new config file.
	public static let fileDefaults = """
		"folderSnap": { "enabled": true, "clickFinderWindowToJump": true, "showFloatingHud": true, "excludedBundleIds": [] }
	"""

	private enum CodingKeys: String, CodingKey {
		case enabled, clickFinderWindowToJump, showFloatingHud, excludedBundleIds
	}

	/// Decodes the section, using the default for every key that is absent, so
	/// older files and partial sections keep working.
	/// - Parameter decoder: The decoder positioned at the section.
	/// - Throws: A decoding error if a key has the wrong type.
	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let defaults = FolderSnapConfig()
		enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
		clickFinderWindowToJump = try container.decodeIfPresent(Bool.self, forKey: .clickFinderWindowToJump)
			?? defaults.clickFinderWindowToJump
		showFloatingHud = try container.decodeIfPresent(Bool.self, forKey: .showFloatingHud) ?? defaults.showFloatingHud
		excludedBundleIds = try container.decodeIfPresent([String].self, forKey: .excludedBundleIds)
			?? defaults.excludedBundleIds
	}

	/// One line with every setting, for the daemon log.
	public var summary: String {
		"enabled=\(enabled) clickFinderWindowToJump=\(clickFinderWindowToJump)"
			+ " showFloatingHud=\(showFloatingHud) excludedBundleIds=[\(excludedBundleIds.joined(separator: ", "))]"
	}

	/// Validates the folderSnap section. Unknown keys only warn; a wrong type
	/// rejects the whole file, like every other section.
	/// - Parameters:
	///   - object: The section's JSON object.
	///   - warnings: Receives non-fatal messages.
	/// - Returns: The configuration, with defaults for absent keys.
	/// - Throws: ConfigError for a wrong type or an empty bundle ID.
	public static func parse(_ object: [String: Any], _ warnings: inout [String]) throws -> FolderSnapConfig {
		warnUnknownKeys(object, known: Set(keys), in: "folderSnap.", &warnings)
		let config = try decodeSection(FolderSnapConfig.self, object, "folderSnap")
		guard config.excludedBundleIds.count <= 100, !config.excludedBundleIds.contains(where: { $0.isEmpty }) else {
			throw ConfigError(reason: "folderSnap.excludedBundleIds must hold 0 to 100 non-empty strings")
		}
		return config
	}
}
