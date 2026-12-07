// Role: Config file location and shared parsing helpers.

import Foundation

// The real home folder. NSHomeDirectory() is the container inside the sandbox.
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
	public init(reason: String) {
		self.reason = reason
	}
}

public func warnUnknownKeys(_ object: [String: Any], known: Set<String>, in section: String, _ warnings: inout [String]) {
	for key in object.keys.sorted() where !known.contains(key) {
		warnings.append("unknown key \"\(section)\(key)\" ignored")
	}
}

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
