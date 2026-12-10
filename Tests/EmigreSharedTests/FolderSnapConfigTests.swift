// Role: Tests for the folderSnap section: defaults, round trips and old files.

import Foundation
import Testing
@testable import EmigreShared

/// Encoding and decoding with JSONEncoder and JSONDecoder keeps every field.
@Test func folderSnapConfigRoundTrips() throws {
	var config = FolderSnapConfig()
	config.enabled = false
	config.clickFinderWindowToJump = false
	config.showFloatingHud = true
	config.excludedBundleIds = ["com.example.App"]
	let data = try JSONEncoder().encode(config)
	#expect(try JSONDecoder().decode(FolderSnapConfig.self, from: data) == config)
}

/// A partial section fills the missing keys with the defaults.
@Test func folderSnapPartialSectionUsesDefaults() throws {
	let config = try JSONDecoder().decode(FolderSnapConfig.self, from: Data(#"{ "enabled": false }"#.utf8))
	#expect(!config.enabled)
	#expect(config.clickFinderWindowToJump && config.showFloatingHud && config.excludedBundleIds.isEmpty)
}

/// A config file written before FolderSnap existed loads without warnings and
/// gets the default FolderSnap settings.
@Test func folderSnapAbsentFromOldFile() throws {
	let old = #"{ "version": 1, "zoom": { "enabled": true } }"#
	let result = try parseConfig(Data(old.utf8))
	#expect(result.warnings.isEmpty)
	#expect(result.config.folderSnap == FolderSnapConfig())
}

/// The new default file holds the section, and its values are parsed.
@Test func folderSnapInDefaultFileAndParsed() throws {
	#expect(initialConfigText().contains("\"folderSnap\""))
	let text = #"{ "version": 1, "folderSnap": { "showFloatingHud": false, "excludedBundleIds": ["com.a.b"], "x": 1 } }"#
	let result = try parseConfig(Data(text.utf8))
	#expect(!result.config.folderSnap.showFloatingHud)
	#expect(result.config.folderSnap.excludedBundleIds == ["com.a.b"])
	#expect(result.warnings.contains { $0.contains("folderSnap.x") })
}

/// A wrong type rejects the file, like every other section.
@Test func folderSnapWrongTypeIsRejected() {
	#expect(throws: ConfigError.self) {
		try parseConfig(Data(#"{ "folderSnap": { "enabled": "yes" } }"#.utf8))
	}
}
