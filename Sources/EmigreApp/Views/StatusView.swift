// Role: The Status pane: daemon state and privacy permission checks.

import AppKit
import EmigreShared
import FinderSync
import SwiftUI

enum SettingsPane {
	// macOS 27 calls this pane Device Control and Data Access (formerly Accessibility);
	// the anchor kept its old name.
	static let deviceControl = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
	static let inputMonitoring = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"

	/// Opens a System Settings pane.
	/// - Parameter address: An x-apple.systempreferences URL.
	static func open(_ address: String) {
		if let url = URL(string: address) {
			NSWorkspace.shared.open(url)
		}
	}
}

struct HealthRow: View {
	let title: String
	let badge: Badge
	let detail: String
	var buttonTitle: String?
	var buttonHelp = ""
	var action: (() -> Void)?
	@Environment(\.theme) private var theme

	/// One health line: badge, title, detail and an optional button.
	var body: some View {
		HStack(alignment: .center, spacing: 10) {
			BadgeView(badge: badge)
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(title).foregroundStyle(theme.primaryText)
					BadgeWord(badge: badge)
				}
				Hint(detail)
			}
			Spacer(minLength: 8)
			if let buttonTitle = buttonTitle, let action = action {
				DVButton(buttonTitle, help: buttonHelp, caption: "", action: action)
			}
		}
	}
}

struct StatusView: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var daemon: DaemonController
	@EnvironmentObject private var health: HealthMonitor
	@Environment(\.theme) private var theme

	private let dateFormat = Date.FormatStyle(date: .abbreviated, time: .standard)

	/// The service state, permissions and setup help.
	var body: some View {
		PaneScroll {
			if let banner = versionProblem {
				Banner(badge: .warning, title: banner.title, detail: banner.detail)
			}
			DVSection("Background Service") {
				DVInfoGrid(rows: serviceRows)
				if let result = daemon.lastResult {
					Banner(badge: daemon.lastFailed ? .bad : .ok, title: daemon.lastFailed ? "Last action failed" : "Done",
						detail: result)
				}
			}
			if isOff {
				offCard
			} else {
				healthSection
			}
			setupHelp
			DVDivider()
			HStack {
				Spacer()
				DVButton("Uninstall...", systemImage: "trash", role: .destructive, placement: .trailing,
					help: "Stops EmigreDaemon and removes the LaunchAgent, the Finder extension registration, the config folder (to the Trash), any copy in /usr/local/bin (asks for an administrator password or Touch ID) and this app (to the Trash). Asks for confirmation first.",
					caption: "Asks first") {
					model.confirmUninstall()
				}
				.disabled(daemon.busy != nil)
			}
		}
	}

	/// true when the service is switched off or not loaded, so nothing can be checked.
	private var isOff: Bool {
		daemon.state == .disabled || daemon.state == .stopped
	}

	/// State, label, version and start time.
	private var serviceRows: [(label: String, value: String)] {
		[
			("State", daemon.state.title),
			("Label", "\(daemonLabel) in \(daemon.domain)"),
			("Version", health.status.map { "EmigreDaemon \($0.version), pid \($0.pid)" } ?? "Not running"),
			("Running since", health.status.map { $0.startedAt.formatted(dateFormat) } ?? "Not running")
		]
	}

	/// Shown instead of the health rows while Emigre is off.
	private var offCard: some View {
		DVSection("Permissions and Health") {
			Hint("Emigre is turned off. Turn Enabled on above to check daemon permissions and event tap health.")
		}
	}

	/// The five permission and health checks.
	private var healthSection: some View {
		DVSection("Permissions and Health", footer: health.refreshedAt.map {
			"Checked \($0.formatted(date: .omitted, time: .standard)). Rechecked when this window becomes active."
		}) {
			HealthRow(title: "Device Control and Data Access", badge: accessibilityBadge,
				detail: accessibilityDetail,
				buttonTitle: "Open Settings...",
				buttonHelp: "Opens System Settings > Privacy & Security > Device Control and Data Access (called Accessibility before macOS 27). Turn on EmigreDaemon there; if it is missing, click + and add \(activeDaemonPath()).") {
				SettingsPane.open(SettingsPane.deviceControl)
			}
			DVDivider()
			HealthRow(title: "Input Monitoring", badge: inputBadge, detail: inputDetail,
				buttonTitle: "Open Settings...",
				buttonHelp: "Opens System Settings > Privacy & Security > Input Monitoring. Turn on EmigreDaemon there, then click Restart.") {
				SettingsPane.open(SettingsPane.inputMonitoring)
			}
			DVDivider()
			HealthRow(title: "Finder Extension", badge: extensionBadge, detail: extensionDetail,
				buttonTitle: "Open Settings...",
				buttonHelp: "Opens the system's Finder extension settings (Login Items & Extensions), where Emigre can be turned on.") {
				FIFinderSyncController.showExtensionManagementInterface()
			}
			DVDivider()
			HealthRow(title: "Event Tap", badge: tapBadge, detail: tapDetail)
			DVDivider()
			HealthRow(title: "Configuration", badge: configBadge, detail: configDetail)
		}
	}

	/// The steps to grant the permissions, with the daemon's path at hand.
	private var setupHelp: some View {
		let path = activeDaemonPath()
		return DVSection("Setup Help", footer: "Reinstalled with ad-hoc signing? Remove the old EmigreDaemon entry from both lists first.") {
			VStack(alignment: .leading, spacing: 6) {
				step(1, "In the Privacy list click +, press Cmd+Shift+G and paste \(path)")
				step(2, "Enable it in both Device Control and Data Access and Input Monitoring")
				step(3, "Click Restart")
			}
			HStack(spacing: 12) {
				DVButton("Reveal EmigreDaemon", systemImage: "folder",
					help: "Shows \(path) in Finder, so it can be dragged into the Privacy lists.",
					caption: "") {
					NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: activeDaemonPath())])
				}
				DVButton("Copy Path", systemImage: "doc.on.doc",
					help: "Copies \(path). In the + file panel press Cmd+Shift+G and paste it.",
					caption: "") {
					NSPasteboard.general.clearContents()
					NSPasteboard.general.setString(activeDaemonPath(), forType: .string)
				}
			}
		}
	}

	/// One numbered setup step.
	private func step(_ number: Int, _ text: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 8) {
			Text("\(number).").foregroundStyle(theme.secondaryText)
			Text(text)
				.foregroundStyle(theme.primaryText)
				.fixedSize(horizontal: false, vertical: true)
		}
		.font(.callout)
	}

	/// The text for checks that cannot run because the daemon is off.
	private var daemonQuiet: String {
		switch daemon.state {
		case .disabled, .stopped: return "Turn Emigre on to check."
		case .notInstalled: return "EmigreDaemon is not installed."
		default: return health.statusMissing
			? "EmigreDaemon did not answer. It may be an older version; run ./install.sh." : "Checking..."
		}
	}

	/// A banner when the running daemon is not the version bundled with this app.
	private var versionProblem: (title: String, detail: String)? {
		if let status = health.status, status.version != emigreVersion {
			return ("EmigreDaemon \(status.version) is running; this app is \(emigreVersion)",
				"Run ./install.sh again so the background service and the app match.")
		}
		if daemon.state.isOn && health.statusMissing {
			return ("EmigreDaemon does not answer status requests",
				"It is probably older than this app (1.0 has no status service). Run ./install.sh.")
		}
		return nil
	}

	/// Status of Device Control and Data Access (Accessibility before macOS 27).
	private var accessibilityBadge: Badge {
		guard let status = health.status else { return .unknown }
		return status.accessibility ? .ok : .bad
	}

	/// Explains the Device Control and Data Access state.
	private var accessibilityDetail: String {
		guard let status = health.status else { return daemonQuiet }
		return status.accessibility ? "Granted. Needed for the event tap, renaming new files and Toggle Hidden Files."
			: "Missing. Scroll zoom and hotkeys cannot work; EmigreDaemon restarts itself once it is granted."
	}

	/// Status of Input Monitoring.
	private var inputBadge: Badge {
		guard let status = health.status else { return .unknown }
		return status.inputMonitoring ? .ok : .bad
	}

	/// Explains the Input Monitoring state.
	private var inputDetail: String {
		guard let status = health.status else { return daemonQuiet }
		return status.inputMonitoring ? "Granted. Lets EmigreDaemon see scroll and key events."
			: "Missing. Grant it, then click Restart."
	}

	/// Status of the Finder extension.
	private var extensionBadge: Badge {
		switch health.extensionState {
		case .enabled: return .ok
		case .disabled: return daemon.state.isOn ? .bad : .warning
		case .notRegistered: return .bad
		case .unknown: return .unknown
		}
	}

	/// Explains the Finder extension state.
	private var extensionDetail: String {
		switch health.extensionState {
		case .enabled: return "Enabled. Right-click empty space in a Finder window to see the menu."
		case .disabled:
			return daemon.state.isOn ? "Turned off in System Settings. Turn it on to get the Finder menu."
				: "Off together with Emigre; the master switch turns it back on."
		case .notRegistered: return "Not registered with macOS. Run ./install.sh."
		case .unknown: return "Checking..."
		}
	}

	/// Status of the event tap.
	private var tapBadge: Badge {
		guard let status = health.status else { return .unknown }
		return status.tap == .running ? .ok : .bad
	}

	/// Explains the event tap state and the last recovery.
	private var tapDetail: String {
		guard let status = health.status else { return daemonQuiet }
		var text: String
		switch status.tap {
		case .running: text = "Active. Re-enabled automatically after a timeout, sleep or screen wake."
		case .disabled: text = "Disabled by macOS. EmigreDaemon re-enables it within 10 seconds."
		case .missing: text = "No event tap: grant Device Control and Data Access and Input Monitoring, then Restart."
		}
		if let date = status.lastTapRecovery, let reason = status.lastTapRecoveryReason {
			text += " Last recovery: \(reason) at \(date.formatted(date: .omitted, time: .standard))."
		}
		if status.hotkeysSuspended {
			text += " Hotkeys are paused while a shortcut is recorded."
		}
		return text
	}

	/// Status of the config file as the daemon last read it.
	private var configBadge: Badge {
		guard let status = health.status else { return .unknown }
		if status.configError != nil { return .bad }
		return status.configWarnings.isEmpty ? .ok : .warning
	}

	/// Explains the config state, errors and warnings.
	private var configDetail: String {
		guard let status = health.status else { return daemonQuiet }
		if let error = status.configError {
			return "Rejected: \(error). EmigreDaemon keeps the previous settings."
		}
		if !status.configWarnings.isEmpty {
			return "Loaded with warnings: " + status.configWarnings.joined(separator: "; ")
		}
		if let date = status.configLoadedAt {
			return "Loaded \(date.formatted(date: .omitted, time: .standard)) from \(configPath)."
		}
		return "Not loaded yet."
	}
}
