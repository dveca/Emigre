// Role: Tests for the displays section: default, old files and explicit off.

import Foundation
import Testing
@testable import EmigreShared

@Test func displaysDefaultsOnForOldFile() throws {
	let result = try parseConfig(Data(#"{ "version": 1 }"#.utf8))
	#expect(result.config.displays.redetectAfterWake)
}

@Test func displaysCanBeSwitchedOff() throws {
	let result = try parseConfig(Data(#"{ "version": 1, "displays": { "redetectAfterWake": false } }"#.utf8))
	#expect(!result.config.displays.redetectAfterWake)
}

@Test func displaysInDefaultFile() throws {
	#expect(initialConfigText().contains("\"displays\""))
	#expect(try parseConfig(Data(initialConfigText().utf8)).warnings.isEmpty)
}
