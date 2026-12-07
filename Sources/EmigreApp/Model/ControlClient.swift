// Role: XPC client that talks to the daemon over the control Mach service.

import EmigreShared
import Foundation

private final class Once: @unchecked Sendable {
	private let lock = NSLock()
	private var continuation: CheckedContinuation<Data?, Never>?

	init(_ continuation: CheckedContinuation<Data?, Never>) {
		self.continuation = continuation
	}

	func resume(_ value: Data?) {
		lock.lock()
		let pending = continuation
		continuation = nil
		lock.unlock()
		pending?.resume(returning: value)
	}
}

// Talks to EmigreDaemon over com.donveca.Emigre.control. One connection is kept
// while the app runs, so EmigreDaemon notices at once when the app goes away (and
// resumes hotkeys that were paused for the shortcut recorder).
/// Talks to the daemon over its control Mach service. One connection is kept
/// while the app runs so the daemon sees at once when the app goes away.
final class ControlClient: @unchecked Sendable {
	private let lock = NSLock()
	private var connection: NSXPCConnection?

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

	// nil when EmigreDaemon is off, too old to have the service, or does not answer in 2 s.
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

	private func decode(_ data: Data?) -> DaemonStatus? {
		data.flatMap { try? JSONDecoder().decode(DaemonStatus.self, from: $0) }
	}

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
