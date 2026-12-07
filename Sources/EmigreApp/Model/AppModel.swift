// Role: App-wide state: saving, waiting for the daemon to apply a save, uninstall.

import AppKit
import EmigreShared

// Owns the app's state. Lives as long as the app, so unsaved edits survive the
// window being closed and reopened (for example after "Cancel" on quit).
@MainActor
final class AppModel: ObservableObject {
	let config = ConfigDocument()
	let daemon = DaemonController()
	let health = HealthMonitor()
	let control = ControlClient()
	let recorder: KeyRecorder
	// The sidebar selection. Kept here so it survives the window being reopened.
	@Published var pane: Pane? = .status
	var reopenWindow: (() -> Void)?
	private var refreshTask: Task<Void, Never>?

	/// Loads config.json and wires the daemon controller to refresh the health checks.
	init() {
		recorder = KeyRecorder(control: control)
		daemon.onChange = { [weak self] in self?.refreshHealth() }
		config.load()
	}

	/// Refreshes the daemon state, the health checks and the disk check together.
	/// A newer call cancels an older one still in flight.
	func refreshAll() {
		refreshTask?.cancel()
		refreshTask = Task {
			await daemon.refresh()
			await health.refresh(daemonOn: daemon.state.isOn, control: control)
			config.checkDisk()
		}
	}

	/// Refreshes only the health checks, after a daemon action.
	private func refreshHealth() {
		Task {
			await health.refresh(daemonOn: daemon.state.isOn, control: control)
		}
	}

	/// The master switch.
	/// - Parameter on: true to turn Emigre on, false to turn it off.
	func setEnabled(_ on: Bool) {
		Task {
			if on {
				await daemon.turnOn()
			} else {
				await daemon.turnOff()
			}
		}
	}

	/// Restarts the daemon, for example after granting Input Monitoring.
	func restart() {
		Task {
			await daemon.restart()
		}
	}

	/// Saves, then watches the daemon pick the file up (it checks once a second).
	/// - Parameter force: true to overwrite a file another program changed.
	/// - Returns: true if the file was written.
	@discardableResult
	func save(force: Bool = false) -> Bool {
		guard let savedAt = config.save(force: force) else { return false }
		Task {
			await confirmApplied(since: savedAt)
		}
		return true
	}

	/// Polls the daemon for up to 4 s until it reports a config check after the save,
	/// so the save bar can say applied, rejected or no answer.
	/// - Parameter savedAt: When the file was written.
	private func confirmApplied(since savedAt: Date) async {
		guard daemon.state.isOn else {
			config.applyState = .daemonOff
			return
		}
		config.applyState = .waiting
		for _ in 0..<8 {
			try? await Task.sleep(nanoseconds: 500_000_000)
			guard let status = await control.status() else { continue }
			health.update(status)
			guard let checked = status.configCheckedAt, checked > savedAt else { continue }
			if let error = status.configError {
				config.applyState = .rejected(error)
			} else {
				config.applyState = .applied(warnings: status.configWarnings.count)
			}
			return
		}
		config.applyState = .noAnswer
	}

	/// File > Reload from Disk. Asks before throwing away unsaved edits.
	func reloadFromDisk() {
		if config.isDirty {
			let alert = NSAlert()
			alert.messageText = "Discard your changes and reload config.json?"
			alert.informativeText = "The settings shown here are replaced with the file as it is on disk now."
			alert.addButton(withTitle: "Reload")
			alert.addButton(withTitle: "Cancel")
			guard alert.runModal() == .alertFirstButtonReturn else { return }
		}
		config.load()
	}

	/// Final dialog after an uninstall. macOS does not let an app remove its own
	/// privacy entries, so the user is told where to delete them. Both buttons
	/// lead to quitting (the caller terminates the app afterwards).
	/// - Parameter report: Problem lines to show above the reminder; empty on success.
	private func showUninstallReminder(report: [String]) {
		let alert = NSAlert()
		alert.messageText = "Emigre Uninstalled"
		var text = "Emigre has been uninstalled. One last step: open System Settings -> Privacy & Security "
			+ "and remove EmigreDaemon from Device Control and Data Access (called Accessibility on older "
			+ "macOS versions) and Input Monitoring."
		if !report.isEmpty {
			text += "\n\nProblems:\n" + report.map { "- " + $0 }.joined(separator: "\n")
		}
		alert.informativeText = text
		alert.addButton(withTitle: "Open System Settings")
		alert.addButton(withTitle: "Done")
		let why = WhyDisclosure(alert: alert)
		alert.accessoryView = why.view
		if alert.runModal() == .alertFirstButtonReturn,
			let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
			NSWorkspace.shared.open(url)
		}
	}

	/// Asks, then runs the uninstall and quits. Nothing is removed before the user
	/// confirms, and the report lists every step with its result.
	func confirmUninstall() {
		let alert = NSAlert()
		alert.alertStyle = .critical
		alert.messageText = "Uninstall Emigre?"
		alert.informativeText = """
			This stops EmigreDaemon and removes:
			- the LaunchAgent \(daemon.plistPath)
			- the Finder extension registration
			- \(configDirectory) (moved to the Trash, with your templates)
			- /usr/local/bin/EmigreDaemon and /usr/local/bin/emigred, if present (macOS asks for an administrator password or Touch ID)
			- \(Bundle.main.bundlePath) (moved to the Trash)

			Scroll zoom, hotkeys and the Finder menu stop working. Privacy entries for EmigreDaemon stay in System Settings until you remove them.
			"""
		alert.addButton(withTitle: "Uninstall")
		alert.addButton(withTitle: "Cancel")
		alert.buttons.first?.hasDestructiveAction = true
		guard alert.runModal() == .alertFirstButtonReturn else { return }
		Task {
			recorder.stop()
			let report = await daemon.uninstall()
			showUninstallReminder(report: daemon.lastFailed ? report : [])
			config.discardChanges()
			NSApp.terminate(nil)
		}
	}
}


/// The collapsed "Why?" explanation shown inside the uninstall reminder.
///
/// It is a class because the disclosure button needs a target object, and it
/// must stay alive as long as the alert does (the alert keeps `view`, whose
/// button keeps this object as its target).
@MainActor
private final class WhyDisclosure: NSObject {
	private let alert: NSAlert
	private let explanation: NSTextField
	private let stack: NSStackView
	private let button: NSButton

	/// The accessory view: a disclosure triangle with a "Why?" label, and the
	/// hidden explanation below it.
	var view: NSView { stack }

	/// Builds the control in its collapsed state.
	/// - Parameter alert: The alert to re-layout when the text appears or hides.
	init(alert: NSAlert) {
		self.alert = alert
		button = NSButton()
		button.setButtonType(.pushOnPushOff)
		button.bezelStyle = .disclosure
		button.title = ""
		let label = NSTextField(labelWithString: "Why?")
		let header = NSStackView(views: [button, label])
		header.orientation = .horizontal
		explanation = NSTextField(wrappingLabelWithString: "macOS doesn't let apps remove their own privacy "
			+ "permissions. Leaving the old entry behind can block Emigre from working if you reinstall it later.")
		// A fixed width makes the label wrap instead of widening the alert.
		explanation.preferredMaxLayoutWidth = 360
		explanation.isHidden = true
		stack = NSStackView(views: [header, explanation])
		stack.orientation = .vertical
		stack.alignment = .leading
		super.init()
		button.target = self
		button.action = #selector(toggle)
		resize()
	}

	/// Shows or hides the explanation.
	/// - Parameter sender: The disclosure button.
	@objc private func toggle(_ sender: NSButton) {
		explanation.isHidden = sender.state != .on
		resize()
	}

	/// An accessory view is not auto-sized, so its frame is set by hand and the
	/// alert is laid out again to make room.
	private func resize() {
		stack.frame.size = NSSize(width: 360, height: stack.fittingSize.height)
		alert.layout()
	}
}
