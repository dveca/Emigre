// Role: The displays section of config.json: recovery of external displays after wake.

import Foundation

/// The "displays" section of config.json. Every key is optional.
public struct DisplaysConfig: Codable, Equatable {
	public var redetectAfterWake = true

	/// Creates a configuration with every option at its default.
	public init() {}

	/// As written to a new config file.
	public static let fileDefaults = """
		"displays": { "redetectAfterWake": true }
	"""

	private enum CodingKeys: String, CodingKey {
		case redetectAfterWake
	}

	/// Decodes the section, using the default for an absent key.
	/// - Parameter decoder: The decoder positioned at the section.
	/// - Throws: A decoding error if a key has the wrong type.
	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		redetectAfterWake = try container.decodeIfPresent(Bool.self, forKey: .redetectAfterWake) ?? true
	}

	/// One line for the daemon log.
	public var summary: String {
		"redetectAfterWake=\(redetectAfterWake)"
	}

	/// Validates the displays section.
	/// - Parameters:
	///   - object: The section's JSON object.
	///   - warnings: Receives non-fatal messages.
	/// - Returns: The configuration, with defaults for absent keys.
	/// - Throws: ConfigError for a wrong type.
	public static func parse(_ object: [String: Any], _ warnings: inout [String]) throws -> DisplaysConfig {
		warnUnknownKeys(object, known: ["redetectAfterWake"], in: "displays.", &warnings)
		return try decodeSection(DisplaysConfig.self, object, "displays")
	}
}
