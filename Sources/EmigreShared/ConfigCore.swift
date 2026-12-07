// Role: Config file location and shared parsing helpers.

import Foundation

/// The user's real home folder, found through the password database because
/// NSHomeDirectory() is the app container inside the sandbox.
/// - Returns: The home folder path.
public func realHomeDirectory() -> String {
	if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
		return String(cString: dir)
	}
	return NSHomeDirectory()
}

// In the sandboxed extension these must stay inside the read-only exception
// declared in Bundles/EmigreFinderExtension/FinderSync.entitlements.
public let configDirectory: String = {
	// Only a sandbox container needs the lookup.
	let home = NSHomeDirectory()
	return (home.contains("/Library/Containers/") ? realHomeDirectory() : home) + "/.config/emigre"
}()
public let configPath = configDirectory + "/config.json"
public let templatesDirectory = configDirectory + "/templates"
public let maxConfigBytes = 64 * 1024

public struct ConfigError: Error {
	public let reason: String
	/// Creates a config error.
	///
	/// - Parameter reason: A message for the user, shown in Emigre.app and the log.
	public init(reason: String) {
		self.reason = reason
	}
}

/// Adds a warning for each key that is not known, so a typo is visible but
/// never fatal.
/// - Parameters:
///   - object: The section being checked.
///   - known: The keys that are valid there.
///   - section: A prefix for the message ("zoom." or "" for the top level).
///   - warnings: Receives the messages.
public func warnUnknownKeys(_ object: [String: Any], known: Set<String>, in section: String, _ warnings: inout [String]) {
	for key in object.keys.sorted() where !known.contains(key) {
		warnings.append("unknown key \"\(section)\(key)\" ignored")
	}
}

/// Decodes a section object into a Codable type.
/// - Parameters:
///   - type: The type to decode.
///   - object: The section's JSON object.
///   - name: The section name, for the error message.
/// - Returns: The decoded value.
/// - Throws: ConfigError naming the field with a wrong type.
public func decodeSection<T: Decodable>(_ type: T.Type, _ object: [String: Any], _ name: String) throws -> T {
	do {
		let data = try JSONSerialization.data(withJSONObject: object)
		return try JSONDecoder().decode(type, from: data)
	} catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context),
		let DecodingError.dataCorrupted(context) {
		let field = context.codingPath.map { $0.stringValue }.joined(separator: ".")
		throw ConfigError(reason: "invalid value at \(name).\(field)")
	}
}

/// Reads config.json with checks that keep a bad file from hurting the daemon.
/// - Returns: The file contents.
/// - Throws: ConfigError if it is missing, not a regular file, over 64 KB or unreadable.
public func readConfigData() throws -> Data {
	var info = stat()
	guard stat(configPath, &info) == 0 else {
		throw ConfigError(reason: "file is missing or unreadable")
	}
	// Check the type before opening: reading a FIFO would block the event tap.
	guard (info.st_mode & S_IFMT) == S_IFREG else {
		throw ConfigError(reason: "not a regular file")
	}
	guard info.st_size <= off_t(maxConfigBytes) else {
		throw ConfigError(reason: "file is larger than 64 KB")
	}
	guard let data = FileManager.default.contents(atPath: configPath) else {
		throw ConfigError(reason: "file is unreadable")
	}
	return data
}
