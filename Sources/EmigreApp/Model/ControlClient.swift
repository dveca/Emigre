// Role: XPC client that talks to the daemon over the control Mach service.

import EmigreShared
import Foundation

private final class Once: @unchecked Sendable {
	private let lock = NSLock()
	private var continuation: CheckedContinuation<Data?, Never>?

	/// Wraps a continuation so it can be resumed only once.
	///
	/// - Parameter continuation: The continuation to resume exactly once.
	init(_ continuation: CheckedContinuation<Data?, Never>) {
		self.continuation = continuation
	}

	/// Resumes the continuation the first time only. A reply, an error and the
	/// timeout can all arrive; whichever is first wins and the rest are ignored.
	/// - Parameter value: The reply data, or nil for failure.
	func resume(_ value: Data?) {
		lock.lock()
		let pending = continuation
		continuation = nil
		lock.unlock()
		pending?.resume(returning: value)
	}
}

/// Talks to the daemon over its control Mach service. One connection is kept
/// while the app runs so the daemon sees at once when the app goes away.
final class ControlClient: @unchecked Sendable {
	private let lock = NSLock()
	private var connection: NSXPCConnection?

	/// Gets the shared XPC connection to the daemon.
	///
	/// - Returns: The shared connection, created on first use. Its handlers drop it when launchd or the daemon ends it, so the next call reconnects.
	private func currentConnection() -> NSXPCConnection {
		lock.lock()
		defer { lock.unlock() }
		if let connection = connection {
			return connection
		}
		let fresh = NSXPCConnection(machServiceName: controlServiceName, options: [])
		fresh.remoteObjectInterface = NSXPCInterface(with: DaemonControl.self)
		fresh.invalidationHandler = { [weak self, weak fresh] in
			self?.drop(fresh)
		}
		fresh.resume()
		connection = fresh
		return fresh
	}

	/// Forgets a dead connection.
	/// - Parameter old: The connection that ended; ignored if a newer one is already in use.
	private func drop(_ old: NSXPCConnection?) {
		lock.lock()
		if connection === old {
			connection = nil
		}
		lock.unlock()
	}

	/// Closes the connection, which also resumes hotkeys the daemon had paused.
	func invalidate() {
		lock.lock()
		let old = connection
		connection = nil
		lock.unlock()
		old?.invalidate()
	}

	/// Asks the daemon for its status.
	///
	/// - Returns: The daemon status, or `nil` if it is off or does not answer in 2 s.
	func status() async -> DaemonStatus? {
		decode(await call { proxy, reply in proxy.status(reply: reply) })
	}

	@discardableResult
	/// Pauses the daemon's hotkeys while a shortcut is recorded.
	/// - Parameter seconds: How long to pause; 0 resumes at once.
	/// - Returns: The new status, or `nil` if the daemon did not answer.
	func suspendHotkeys(_ seconds: Int) async -> DaemonStatus? {
		decode(await call { proxy, reply in proxy.suspendHotkeys(seconds, reply: reply) })
	}

	/// Decodes a status reply.
	///
	/// - Parameter data: A JSON encoded DaemonStatus.
	/// - Returns: The status, or nil if the data is missing or malformed.
	private func decode(_ data: Data?) -> DaemonStatus? {
		data.flatMap { try? JSONDecoder().decode(DaemonStatus.self, from: $0) }
	}

	/// Makes one XPC call with a 2 s timeout, since a daemon that is starting up or
	/// stuck must not freeze the window.
	/// - Parameter body: Performs the call on the remote object and passes its reply on.
	/// - Returns: The reply data, or nil on error or timeout.
	private func call(_ body: @escaping (DaemonControl, @escaping (Data) -> Void) -> Void) async -> Data? {
		let connection = currentConnection()
		return await withCheckedContinuation { continuation in
			let once = Once(continuation)
			let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
				// Interrupted or refused: the next call starts a new connection.
				self?.drop(connection)
				connection.invalidate()
				once.resume(nil)
			} as? DaemonControl
			guard let proxy = proxy else {
				once.resume(nil)
				return
			}
			body(proxy) { once.resume($0) }
			DispatchQueue.global().asyncAfter(deadline: .now() + 2) { once.resume(nil) }
		}
	}
}
