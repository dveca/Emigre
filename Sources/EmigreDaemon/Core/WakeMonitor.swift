import AppKit

// After sleep, a screen wake or a switch back to this login session, the
// window server may have dropped or disabled the event tap. Checks it twice,
// because the window server can be late after a wake.
final class WakeMonitor {
	private let check: (String) -> Void
	private var observers: [NSObjectProtocol] = []

	init(check: @escaping (String) -> Void) {
		self.check = check
	}

	func start() {
		let center = NSWorkspace.shared.notificationCenter
		let events: [(Notification.Name, String)] = [
			(NSWorkspace.didWakeNotification, "system wake"),
			(NSWorkspace.screensDidWakeNotification, "screens wake"),
			(NSWorkspace.sessionDidBecomeActiveNotification, "session active")
		]
		for (name, reason) in events {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				self?.woke(reason)
			})
		}
	}

	private func woke(_ reason: String) {
		log("\(reason); checking the event tap")
		for delay in [1.0, 5.0] {
			DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
				self?.check(reason)
			}
		}
	}
}
