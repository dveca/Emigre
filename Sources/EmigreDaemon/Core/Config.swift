// Role: Loads config.json for the daemon and reports validation results.

import EmigreShared
import Foundation

let legacyConfigPath = NSHomeDirectory() + "/.config/winzoom/config.json"

/// Creates config.json (and the templates folder) only if nothing is there.
/// Never overwrites. Zoom settings from the old winzoom file are carried over.
/// - Returns: `true` if a config file exists afterwards.
@discardableResult
func createConfigIfMissing() -> Bool {
	do {
		try FileManager.default.createDirectory(atPath: templatesDirectory, withIntermediateDirectories: true)
	} catch {
		log("warning: cannot create \(templatesDirectory): \(error.localizedDescription)")
	}
	var info = stat()
	if lstat(configPath, &info) == 0 {
		return true
	}
	var legacy: [String: Any] = [:]
	if let data = FileManager.default.contents(atPath: legacyConfigPath) {
		if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
			(try? ZoomConfig.parse(object.filter { $0.key != "version" }, &[String].discard)) != nil {
			legacy = object
			log("migrating zoom settings from \(legacyConfigPath)")
		} else {
			log("warning: \(legacyConfigPath) is invalid; using defaults")
		}
	}
	do {
		try FileManager.default.createDirectory(atPath: configDirectory, withIntermediateDirectories: true)
		try Data(initialConfigText(legacy: legacy).utf8)
			.write(to: URL(fileURLWithPath: configPath), options: .withoutOverwriting)
		log("created config at \(configPath)")
		return true
	} catch {
		log("warning: cannot create \(configPath): \(error.localizedDescription)")
		return false
	}
}

private extension Array where Element == String {
	/// A scratch array for parsing a section whose warnings are not needed.
	/// The setter ignores writes, so appends are dropped.
	static var discard: [String] {
		get { [] }
		set {}
	}
}
