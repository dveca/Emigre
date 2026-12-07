// Role: XPC client the sandboxed extension uses to reach the daemon.

import AppKit
import EmigreShared

/// Sends a request to the daemon over its Mach service, with one connection per request. launchd starts the
/// daemon if it is not running. The extension never waits for the result.
/// - Parameter request: The action and folder to perform.
func send(_ request: FinderRequest) {
	guard let data = try? JSONEncoder().encode(request) else { return }
	let connection = NSXPCConnection(machServiceName: finderServiceName, options: [])
	connection.remoteObjectInterface = NSXPCInterface(with: FinderBridge.self)
	connection.resume()
	let proxy = connection.remoteObjectProxyWithErrorHandler { error in
		logger.error("cannot reach EmigreDaemon: \(error.localizedDescription, privacy: .public)")
		NSSound.beep()
		connection.invalidate()
	} as? FinderBridge
	proxy?.perform(data) { reply in
		// EmigreDaemon beeps and logs its own failures.
		if let result = try? JSONDecoder().decode(FinderReply.self, from: reply), !result.ok {
			logger.error("request failed: \(result.message, privacy: .public)")
		}
		connection.invalidate()
	}
}
