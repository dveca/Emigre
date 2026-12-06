import AppKit
import DVDaemonShared
import FinderSync
import SwiftUI

enum SettingsPane {
	// macOS 27 calls this pane Device Control and Data Access (formerly Accessibility);
	// the anchor kept its old name.
	static let deviceControl = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
	static let inputMonitoring = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"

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
	var buttonCaption = ""
	var action: (() -> Void)?
	@Environment(\.theme) private var theme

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
				DVButton(buttonTitle, help: buttonHelp, caption: buttonCaption, action: action)
			}
		}
	}
}

struct StatusView: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var daemon: DaemonController
	@EnvironmentObject private var health: HealthMonitor

	private let dateFormat = Date.FormatStyle(date: .abbreviated, time: .standard)

	var body: some View {
		PaneScroll {
			if let banner = versionProblem {
				Banner(badge: .warning, title: banner.title, detail: banner.detail)
			}
			DVSection("Background Service") {
				DVInfoRow("State", daemon.state.title)
				DVInfoRow("Label", "\(daemonLabel) in \(daemon.domain)")
				if let status = health.status {
					DVInfoRow("Version", "dvdaemon \(status.version), pid \(status.pid)")
					DVInfoRow("Running since", status.startedAt.formatted(dateFormat))
				}
				if let result = daemon.lastResult {
					Banner(badge: daemon.lastFailed ? .bad : .ok, title: daemon.lastFailed ? "Last action failed" : "Done",
						detail: result)
				}
				DVButton("Uninstall...", systemImage: "trash", role: .destructive,
					help: "Stops dvdaemon and removes the LaunchAgent, the Finder extension registration, the config folder (to the Trash), /usr/local/bin/dvdaemon (asks for an administrator password) and this app (to the Trash). Asks for confirmation first.",
					caption: "Removes DVDaemon completely; asks first") {
					model.confirmUninstall()
				}
				.disabled(daemon.busy != nil)
			}
			DVSection("Permissions and Health", footer: health.refreshedAt.map {
				"Checked \($0.formatted(date: .omitted, time: .standard)). Rechecked when this window becomes active."
			}) {
				HealthRow(title: "Device Control and Data Access (dvdaemon)", badge: accessibilityBadge,
					detail: accessibilityDetail,
					buttonTitle: "Open Settings...",
					buttonHelp: "Opens System Settings > Privacy & Security > Device Control and Data Access (called Accessibility before macOS 27). Turn on dvdaemon there; if it is missing, click + and add /usr/local/bin/dvdaemon.",
					buttonCaption: "Privacy > Device Control and Data Access") {
					SettingsPane.open(SettingsPane.deviceControl)
				}
				DVDivider()
				HealthRow(title: "Input Monitoring (dvdaemon)", badge: inputBadge, detail: inputDetail,
					buttonTitle: "Open Settings...",
					buttonHelp: "Opens System Settings > Privacy & Security > Input Monitoring. Turn on dvdaemon there, then click Restart.",
					buttonCaption: "Privacy > Input Monitoring") {
					SettingsPane.open(SettingsPane.inputMonitoring)
				}
				DVDivider()
				HealthRow(title: "Finder Extension", badge: extensionBadge, detail: extensionDetail,
					buttonTitle: "Open Settings...",
					buttonHelp: "Opens the system's Finder extension settings, where DVDaemon can be turned on.",
					buttonCaption: "Login Items & Extensions") {
					FIFinderSyncController.showExtensionManagementInterface()
				}
				DVDivider()
				HealthRow(title: "Event Tap", badge: tapBadge, detail: tapDetail)
				DVDivider()
				HealthRow(title: "Configuration", badge: configBadge, detail: configDetail)
			}
			DVSection("Setup Help") {
				Hint("Privacy grants belong to the dvdaemon binary. With ad-hoc signing (the default) every reinstall changes its signature, so remove dvdaemon from both lists (Device Control and Data Access, and Input Monitoring) and add it again after ./install.sh.")
				HStack(spacing: 12) {
					DVButton("Reveal dvdaemon", systemImage: "folder",
						help: "Shows /usr/local/bin/dvdaemon in Finder, so it can be dragged into the Privacy lists.",
						caption: "Drag into Privacy lists") {
						NSWorkspace.shared.selectFile(daemonBinaryPath, inFileViewerRootedAtPath: "")
					}
					DVButton("Copy Path", systemImage: "doc.on.doc",
						help: "Copies /usr/local/bin/dvdaemon. In the + file panel press Cmd+Shift+G and paste it.",
						caption: "For Cmd+Shift+G") {
						NSPasteboard.general.clearContents()
						NSPasteboard.general.setString(daemonBinaryPath, forType: .string)
					}
				}
			}
		}
	}

	private var daemonQuiet: String {
		switch daemon.state {
		case .disabled, .stopped: return "Turn DVDaemon on to check."
		case .notInstalled: return "dvdaemon is not installed."
		default: return health.statusMissing
			? "dvdaemon did not answer. It may be an older version; run ./install.sh." : "Checking..."
		}
	}

	private var versionProblem: (title: String, detail: String)? {
		if let status = health.status, status.version != dvdaemonVersion {
			return ("dvdaemon \(status.version) is running; this app is \(dvdaemonVersion)",
				"Run ./install.sh again so the background service and the app match.")
		}
		if daemon.state.isOn && health.statusMissing {
			return ("dvdaemon does not answer status requests",
				"It is probably older than this app (1.0 has no status service). Run ./install.sh.")
		}
		return nil
	}

	private var accessibilityBadge: Badge {
		guard let status = health.status else { return .unknown }
		return status.accessibility ? .ok : .bad
	}

	private var accessibilityDetail: String {
		guard let status = health.status else { return daemonQuiet }
		return status.accessibility ? "Granted. Needed for the event tap, renaming new files and Toggle Hidden Files."
			: "Missing. Scroll zoom and hotkeys cannot work; dvdaemon restarts itself once it is granted."
	}

	private var inputBadge: Badge {
		guard let status = health.status else { return .unknown }
		return status.inputMonitoring ? .ok : .bad
	}

	private var inputDetail: String {
		guard let status = health.status else { return daemonQuiet }
		return status.inputMonitoring ? "Granted. Lets dvdaemon see scroll and key events."
			: "Missing. Grant it, then click Restart."
	}

	private var extensionBadge: Badge {
		switch health.extensionState {
		case .enabled: return .ok
		case .disabled: return daemon.state.isOn ? .bad : .warning
		case .notRegistered: return .bad
		case .unknown: return .unknown
		}
	}

	private var extensionDetail: String {
		switch health.extensionState {
		case .enabled: return "Enabled. Right-click empty space in a Finder window to see the menu."
		case .disabled:
			return daemon.state.isOn ? "Turned off in System Settings. Turn it on to get the Finder menu."
				: "Off together with DVDaemon; the master switch turns it back on."
		case .notRegistered: return "Not registered with macOS. Run ./install.sh."
		case .unknown: return "Checking..."
		}
	}

	private var tapBadge: Badge {
		guard let status = health.status else { return .unknown }
		return status.tap == .running ? .ok : .bad
	}

	private var tapDetail: String {
		guard let status = health.status else { return daemonQuiet }
		var text: String
		switch status.tap {
		case .running: text = "Active. Re-enabled automatically after a timeout, sleep or screen wake."
		case .disabled: text = "Disabled by macOS. dvdaemon re-enables it within 10 seconds."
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

	private var configBadge: Badge {
		guard let status = health.status else { return .unknown }
		if status.configError != nil { return .bad }
		return status.configWarnings.isEmpty ? .ok : .warning
	}

	private var configDetail: String {
		guard let status = health.status else { return daemonQuiet }
		if let error = status.configError {
			return "Rejected: \(error). dvdaemon keeps the previous settings."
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
