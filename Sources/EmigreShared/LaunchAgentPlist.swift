// Role: Builds the LaunchAgent plist and finds the daemon binary, so Emigre.app
//	can install the agent itself when only the app was dragged to /Applications.

import Foundation

/// The daemon copy that ships inside the app bundle. Used when nothing was
/// installed to /usr/local/bin, so a plain drag to /Applications is enough.
public let embeddedDaemonPath = installedAppPath + "/Contents/Helpers/EmigreDaemon"

/// The daemon binary the LaunchAgent should run.
///
/// A copy in /usr/local/bin (written by ./install.sh) wins, so the developer
/// workflow is unchanged; otherwise the copy inside the app is used.
/// - Returns: The path of the binary privacy permissions must be granted to.
public func activeDaemonPath() -> String {
	FileManager.default.isExecutableFile(atPath: daemonBinaryPath) ? daemonBinaryPath : embeddedDaemonPath
}

/// Builds the same agent definition as LaunchAgent/com.donveca.Emigre.plist.
///
/// Both Mach services are declared so launchd starts the daemon on demand when
/// Emigre.app or the Finder extension connects. KeepAlive restarts it only
/// after a failure, so a clean exit (status 0) stays stopped.
/// - Parameter programPath: Absolute path of the daemon binary to run.
/// - Returns: The XML plist text, or `nil` if it cannot be serialized.
public func launchAgentPlistText(programPath: String) -> String? {
	let plist: [String: Any] = [
		"Label": daemonLabel,
		"ProgramArguments": [programPath],
		"MachServices": [finderServiceName: true, controlServiceName: true],
		"RunAtLoad": true,
		"KeepAlive": ["SuccessfulExit": false],
		"ThrottleInterval": 5,
		"LimitLoadToSessionType": "Aqua",
		"ProcessType": "Interactive",
		"StandardOutPath": daemonOutLogPath,
		"StandardErrorPath": daemonErrLogPath
	]
	guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else {
		return nil
	}
	return String(data: data, encoding: .utf8)
}

/// Reads the program path out of an agent plist.
/// - Parameter path: The plist file.
/// - Returns: The first ProgramArguments entry, or `nil` if the file is missing or malformed.
public func launchAgentProgramPath(plistPath path: String) -> String? {
	guard let data = FileManager.default.contents(atPath: path),
		let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
		let plist = object as? [String: Any],
		let arguments = plist["ProgramArguments"] as? [String] else { return nil }
	return arguments.first
}
