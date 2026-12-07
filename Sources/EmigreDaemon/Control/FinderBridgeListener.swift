// Role: XPC listener for the Finder extension (see FinderBridge in EmigreShared).

import EmigreShared
import Foundation

private let maxRequestBytes = 8 * 1024

/// The object behind one extension connection. Requests are size-limited and
/// decoded into a closed set of actions; no shell string ever comes from the
/// sandboxed side.
private final class BridgeEndpoint: NSObject, FinderBridge {
	private let actions: FinderActions

	/// Creates the endpoint for one connection.
	///
	/// - Parameter actions: Performs the decoded requests.
	init(_ actions: FinderActions) {
		self.actions = actions
	}

	/// Decodes and runs one Finder request.
	/// - Parameters:
	///   - request: A JSON encoded FinderRequest, at most 8 KB.
	///   - reply: Receives a JSON encoded FinderReply.
	func perform(_ request: Data, reply: @escaping (Data) -> Void) {
		let answer = { (result: FinderReply) in
			reply((try? JSONEncoder().encode(result)) ?? Data())
		}
		guard request.count <= maxRequestBytes,
			let decoded = try? JSONDecoder().decode(FinderRequest.self, from: request) else {
			answer(FinderReply(ok: false, message: "bad request"))
			return
		}
		DispatchQueue.main.async {
			self.actions.handle(decoded, completion: answer)
		}
	}
}

/// The Finder extension service (com.donveca.Emigre.finder), the second Mach
/// service the daemon vends next to the control service.
final class FinderBridgeListener: NSObject, NSXPCListenerDelegate {
	private let listener = NSXPCListener(machServiceName: finderServiceName)
	private let actions: FinderActions

	/// Creates the listener.
	///
	/// - Parameter actions: Performs the decoded requests.
	init(actions: FinderActions) {
		self.actions = actions
	}

	/// Starts accepting connections.
	func start() {
		listener.delegate = self
		listener.resume()
	}

	/// Accepts a connection only from the installed extension, pinned to its code hash.
	/// - Parameters:
	///   - listener: The listener that received the connection.
	///   - connection: The incoming connection.
	/// - Returns: `true` if the client's signature matches the installed extension.
	func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
		// Accepts only the installed extension.
		guard let requirement = pinnedRequirement(path: installedExtensionPath, identifier: finderExtensionID) else {
			log("warning: finder: cannot read the signature of \(installedExtensionPath); rejecting")
			return false
		}
		connection.setCodeSigningRequirement(requirement)
		connection.exportedInterface = NSXPCInterface(with: FinderBridge.self)
		connection.exportedObject = BridgeEndpoint(actions)
		connection.resume()
		return true
	}
}
