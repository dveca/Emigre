// Role: Records one shortcut from this app's own key events.

import AppKit

// Captures one shortcut from this app's own key events. While it records,
// EmigreDaemon's hotkeys are paused, or pressing an existing shortcut would trigger
// it instead of being captured. They resume on finish, after 30 s, or if the
// app quits (EmigreDaemon resumes them when the connection drops).
@MainActor
final class KeyRecorder: ObservableObject {
	@Published private(set) var activeID: String?
	@Published private(set) var message: String?
	private let control: ControlClient
	private var monitor: Any?
	private var onCapture: ((Int, [String]) -> Void)?
	private var timeout: Task<Void, Never>?
	private var resignObserver: NSObjectProtocol?

	init(control: ControlClient) {
		self.control = control
		resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
			object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.stop()
			}
		}
	}

	func start(id: String, onCapture: @escaping (Int, [String]) -> Void) {
		stop()
		activeID = id
		self.onCapture = onCapture
		message = "Press the new shortcut. Esc cancels."
		let control = self.control
		Task {
			await control.suspendHotkeys(30)
		}
		monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
			let swallow = MainActor.assumeIsolated {
				self?.swallows(event) ?? false
			}
			return swallow ? nil : event
		}
		timeout = Task { [weak self] in
			try? await Task.sleep(nanoseconds: 30_000_000_000)
			if !Task.isCancelled {
				self?.stop()
			}
		}
	}

	// Swallowing the key means Cmd+Q or Cmd+W can be recorded safely.
	private func swallows(_ event: NSEvent) -> Bool {
		let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
		var names: [String] = []
		if flags.contains(.control) { names.append("control") }
		if flags.contains(.option) { names.append("option") }
		if flags.contains(.command) { names.append("command") }
		if flags.contains(.shift) { names.append("shift") }
		if event.keyCode == 53 && names.isEmpty {
			stop()
			return true
		}
		guard names.contains(where: { $0 != "shift" }) else {
			message = "Hold Control, Option or Command with the key (Esc cancels)."
			NSSound.beep()
			return true
		}
		guard event.keyCode < 128 else {
			message = "That key cannot be used. Try another."
			NSSound.beep()
			return true
		}
		onCapture?(Int(event.keyCode), names)
		stop()
		return true
	}

	func stop() {
		if let monitor = monitor {
			NSEvent.removeMonitor(monitor)
		}
		monitor = nil
		timeout?.cancel()
		timeout = nil
		if activeID != nil {
			let control = self.control
			Task {
				await control.suspendHotkeys(0)
			}
		}
		activeID = nil
		onCapture = nil
		message = nil
	}
}
