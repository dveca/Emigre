// Role: Tests for the LaunchAgent plist that Emigre.app writes for itself.

import Foundation
import Testing
@testable import EmigreShared

@Test func launchAgentPlistPointsAtTheGivenBinary() throws {
	let text = try #require(launchAgentPlistText(programPath: embeddedDaemonPath))
	let path = NSTemporaryDirectory() + "emigre-test-\(UUID().uuidString).plist"
	try text.write(toFile: path, atomically: true, encoding: .utf8)
	defer { try? FileManager.default.removeItem(atPath: path) }
	#expect(launchAgentProgramPath(plistPath: path) == embeddedDaemonPath)
	#expect(text.contains(controlServiceName))
	#expect(text.contains(finderServiceName))
}

@Test func missingPlistHasNoProgramPath() {
	#expect(launchAgentProgramPath(plistPath: "/nonexistent/none.plist") == nil)
}
