// Role: XPC listener for Emigre.app (see ControlBridge in EmigreShared): status,
//	config reload and hotkey pausing while a shortcut is recorded.

import EmigreShared
import Foundation

/// One per connection from Emigre.app. Calls arrive on an XPC queue and are
/// moved to the main thread, where all daemon state lives.
private final class ControlEndpoint: NSObject, DaemonControl {
	private let status: () -> DaemonStatus
	private let hotkeys: HotkeyHandler
	// Main thread only.
	private var suspended = false

	/// Creates the listener or endpoint.
	///
	/// - Parameters:
	///   - status: Produces the current daemon status on the main thread.
	///   - hotkeys: The hotkey handler to pause and resume.
	init(status: @escaping () -> DaemonStatus, hotkeys: HotkeyHandler) {
		self.status = status
		self.hotkeys = hotkeys
	}

	/// Replies with the current status as JSON.
	/// - Parameter reply: The XPC reply block.
	private func answer(_ reply: @escaping (Data) -> Void) {
		reply((try? JSONEncoder().encode(status())) ?? Data())
	}

	/// Replies with the daemon status.
	/// - Parameter reply: Receives a JSON encoded DaemonStatus.
	func status(reply: @escaping (Data) -> Void) {
		DispatchQueue.main.async {
			self.answer(reply)
		}
	}

	/// Pauses hotkeys while the app records a shortcut.
	/// - Parameters:
	///   - seconds: How long to pause; 0 resumes at once.
	///   - reply: Receives a JSON encoded DaemonStatus.
	func suspendHotkeys(_ seconds: Int, reply: @escaping (Data) -> Void) {
		DispatchQueue.main.async {
			self.hotkeys.suspend(seconds: seconds)
			self.suspended = seconds > 0
			self.answer(reply)
		}
	}

	/// If the app quits or crashes while recording, hotkeys come back now
	/// instead of after the suspend timeout.
	func connectionEnded() {
		DispatchQueue.main.async {
			if self.suspended {
				self.suspended = false
				self.hotkeys.suspend(seconds: 0)
			}
		}
	}
}

/// The status service for Emigre.app (com.donveca.Emigre.control). launchd owns
/// the Mach service name from the LaunchAgent plist and starts the daemon on demand.
final class ControlListener: NSObject, NSXPCListenerDelegate {
	private let listener = NSXPCListener(machServiceName: controlServiceName)
	private let status: () -> DaemonStatus
	private let hotkeys: HotkeyHandler

	/// Creates the listener or endpoint.
	///
	/// - Parameters:
	///   - status: Produces the current daemon status on the main thread.
	///   - hotkeys: The hotkey handler to pause and resume.
	init(status: @escaping () -> DaemonStatus, hotkeys: HotkeyHandler) {
		self.status = status
		self.hotkeys = hotkeys
	}

	/// Starts accepting connections.
	func start() {
		listener.delegate = self
		listener.resume()
	}

	/// Accepts a connection only from the installed Emigre.app, so no other
	/// process can read status or pause the hotkeys.
	/// - Parameters:
	///   - listener: The listener that received the connection.
	///   - connection: The incoming connection.
	/// - Returns: `true` if the client's signature matches the installed app.
	func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
		// Accepts only the installed app, pinned to its current code hash.
		guard let requirement = pinnedRequirement(path: installedAppPath, identifier: appBundleID) else {
			log("warning: control: cannot read the signature of \(installedAppPath); rejecting")
			return false
		}
		connection.setCodeSigningRequirement(requirement)
		let endpoint = ControlEndpoint(status: status, hotkeys: hotkeys)
		connection.exportedInterface = NSXPCInterface(with: DaemonControl.self)
		connection.exportedObject = endpoint
		// Strong: the endpoint does not hold the connection, so there is no cycle.
		connection.invalidationHandler = { endpoint.connectionEnded() }
		connection.interruptionHandler = { endpoint.connectionEnded() }
		connection.resume()
		return true
	}
}
