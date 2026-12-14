// Role: Re-arms the event tap after sleep, screen wake or a login session switch,
//	when macOS may have silently disabled it, and tells the daemon about sleep
//	and wake so it can drop input state.

import AppKit

/// After sleep, a screen wake or a switch back to this login session, the
/// window server may have dropped or disabled the event tap. Checks it twice,
/// because the window server can be late after a wake.
final class WakeMonitor {
	private let check: (String) -> Void
	private let sleeping: () -> Void
	private let waking: () -> Void
	private var observers: [NSObjectProtocol] = []

	/// Creates the monitor.
	///
	/// - Parameters:
	///   - sleeping: Called as the Mac or its screens go to sleep.
	///   - waking: Called at once when they wake.
	///   - check: Called with the reason after each wake; verifies the tap.
	init(sleeping: @escaping () -> Void, waking: @escaping () -> Void, check: @escaping (String) -> Void) {
		self.sleeping = sleeping
		self.waking = waking
		self.check = check
	}

	/// Starts observing wake and session notifications.
	func start() {
		let center = NSWorkspace.shared.notificationCenter
		let events: [(Notification.Name, String)] = [
			(NSWorkspace.didWakeNotification, "system wake"),
			(NSWorkspace.screensDidWakeNotification, "screens wake"),
			(NSWorkspace.sessionDidBecomeActiveNotification, "session active")
		]
		for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				self?.sleeping()
			})
		}
		for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				self?.waking()
			})
		}
		for (name, reason) in events {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				self?.woke(reason)
			})
		}
	}

	/// Schedules two checks (1 s and 5 s later); the first often runs before the
	/// window server has finished restoring the tap.
	/// - Parameter reason: The notification that fired, for the log.
	private func woke(_ reason: String) {
		log("\(reason); checking the event tap")
		for delay in [1.0, 5.0] {
			DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
				self?.check(reason)
			}
		}
	}
}
