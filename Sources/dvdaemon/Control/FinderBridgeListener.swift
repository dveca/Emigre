import DVDaemonShared
import Foundation

private let maxRequestBytes = 8 * 1024

private final class BridgeEndpoint: NSObject, FinderBridge {
	private let actions: FinderActions

	init(_ actions: FinderActions) {
		self.actions = actions
	}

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

final class FinderBridgeListener: NSObject, NSXPCListenerDelegate {
	private let listener = NSXPCListener(machServiceName: finderServiceName)
	private let actions: FinderActions

	init(actions: FinderActions) {
		self.actions = actions
	}

	func start() {
		listener.delegate = self
		listener.resume()
	}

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
