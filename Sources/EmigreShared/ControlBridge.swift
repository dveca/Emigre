import Foundation

// XPC contract between Emigre.app and the EmigreDaemon LaunchAgent. The service
// name also appears in the LaunchAgent plist. Only the installed app may connect.
public let controlServiceName = "com.donveca.Emigre.control"
public let daemonLabel = "com.donveca.Emigre"
public let daemonBinaryPath = "/usr/local/bin/EmigreDaemon"
public let daemonOutLogPath = "/tmp/emigre.out.log"
public let daemonErrLogPath = "/tmp/emigre.err.log"
// Hotkeys come back on their own after this, even if the app never asks.
public let maxHotkeySuspendSeconds = 60

@objc public protocol DaemonControl {
	// Replies with a JSON encoded DaemonStatus.
	func status(reply: @escaping (Data) -> Void)
	// 0 resumes at once. Replies with a JSON encoded DaemonStatus.
	func suspendHotkeys(_ seconds: Int, reply: @escaping (Data) -> Void)
}

public enum TapState: String, Codable {
	case running, disabled, missing
}

public struct DaemonStatus: Codable, Equatable {
	public var version: String
	public var pid: Int32
	public var startedAt: Date
	// Both are read by EmigreDaemon itself, since the grants belong to its binary.
	public var accessibility: Bool
	public var inputMonitoring: Bool
	public var tap: TapState
	public var lastTapRecovery: Date?
	public var lastTapRecoveryReason: String?
	// The last time the config file was read, and what came of it.
	public var configCheckedAt: Date?
	public var configLoadedAt: Date?
	public var configError: String?
	public var configWarnings: [String]
	public var hotkeysSuspended: Bool

	public init(version: String, pid: Int32, startedAt: Date, accessibility: Bool, inputMonitoring: Bool,
		tap: TapState, lastTapRecovery: Date?, lastTapRecoveryReason: String?, configCheckedAt: Date?,
		configLoadedAt: Date?, configError: String?, configWarnings: [String], hotkeysSuspended: Bool) {
		self.version = version
		self.pid = pid
		self.startedAt = startedAt
		self.accessibility = accessibility
		self.inputMonitoring = inputMonitoring
		self.tap = tap
		self.lastTapRecovery = lastTapRecovery
		self.lastTapRecoveryReason = lastTapRecoveryReason
		self.configCheckedAt = configCheckedAt
		self.configLoadedAt = configLoadedAt
		self.configError = configError
		self.configWarnings = configWarnings
		self.hotkeysSuspended = hotkeysSuspended
	}
}
