import AppKit
import DVDaemonShared
import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
	case status, zoom, hotkeys, finder, diagnostics

	var id: String { rawValue }

	var title: String {
		switch self {
		case .status: return "Status"
		case .zoom: return "Scroll Zoom"
		case .hotkeys: return "Hotkeys"
		case .finder: return "Finder Menu"
		case .diagnostics: return "Diagnostics"
		}
	}

	var systemImage: String {
		switch self {
		case .status: return "heart.text.square"
		case .zoom: return "plus.magnifyingglass"
		case .hotkeys: return "command.square"
		case .finder: return "contextualmenu.and.cursorarrow"
		case .diagnostics: return "stethoscope"
		}
	}

	var caption: String {
		switch self {
		case .status: return "Service and permissions"
		case .zoom: return "Control + scroll"
		case .hotkeys: return "Global shortcuts"
		case .finder: return "Right-click items"
		case .diagnostics: return "Logs and config file"
		}
	}

	var help: String {
		switch self {
		case .status: return "Turn DVDaemon on or off, restart or uninstall it, and check its permissions."
		case .zoom: return "Settings for zooming with Control + scroll wheel or trackpad."
		case .hotkeys: return "Built-in and custom global keyboard shortcuts."
		case .finder: return "What appears when you right-click empty space in a Finder window."
		case .diagnostics: return "Open the logs and the config file, and validate the config."
		}
	}
}

struct RootView: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var config: ConfigDocument
	@Environment(\.openWindow) private var openWindow

	var body: some View {
		NavigationSplitView {
			List(Pane.allCases, selection: $model.pane) { item in
				DVSidebarItem(item.title, systemImage: item.systemImage, help: item.help, caption: item.caption)
					.tag(item)
			}
			.navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
		} detail: {
			VStack(spacing: 0) {
				StatusHeader()
				Divider()
				ConfigBanners()
				detail
				if config.canEdit && (config.isDirty || config.fileMissing || config.applyState != .none) {
					Divider()
					SaveBar()
				}
			}
			.navigationTitle(model.pane?.title ?? "DVDaemon")
		}
		.onAppear {
			model.reopenWindow = { openWindow(id: "main") }
			model.refreshAll()
		}
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			model.refreshAll()
		}
	}

	@ViewBuilder
	private var detail: some View {
		switch model.pane ?? .status {
		case .status: StatusView()
		case .zoom: ZoomView()
		case .hotkeys: HotkeysView()
		case .finder: FinderMenuView()
		case .diagnostics: DiagnosticsView()
		}
	}
}

// Shown on every pane: state, the master switch, Restart and Refresh.
struct StatusHeader: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var daemon: DaemonController
	@EnvironmentObject private var health: HealthMonitor

	private var badge: Badge {
		switch daemon.state {
		case .running: return health.status?.tap == .running || health.status == nil ? .ok : .warning
		case .loaded: return .ok
		case .disabled, .stopped: return .warning
		case .notInstalled: return .bad
		case .unknown: return .unknown
		}
	}

	var body: some View {
		HStack(alignment: .center, spacing: 16) {
			BadgeView(badge: badge)
			VStack(alignment: .leading, spacing: 2) {
				Text("DVDaemon is \(daemon.state.title.lowercased())").font(.headline)
				Hint(daemon.busy ?? daemon.state.detail)
			}
			Spacer(minLength: 8)
			if daemon.busy != nil || health.refreshing {
				ProgressView().controlSize(.small)
			}
			DVToggle("Enabled",
				isOn: Binding(get: { daemon.state.isOn }, set: { model.setEnabled($0) }),
				help: "On: launchctl enable + bootstrap starts dvdaemon and the Finder extension. Off: launchctl disable + bootout stops both and keeps them off across restarts. Nothing is uninstalled and permissions are kept.",
				caption: "Master switch")
				.frame(width: 190)
				.disabled(daemon.busy != nil || daemon.state == .notInstalled || daemon.state == .unknown)
			DVButton("Restart", systemImage: "arrow.triangle.2.circlepath",
				help: "Restarts dvdaemon now (launchctl kickstart -k). Use it after granting Input Monitoring.",
				caption: "kickstart -k") {
				model.restart()
			}
			.disabled(daemon.busy != nil || !daemon.state.isOn)
			DVButton("Refresh", systemImage: "arrow.clockwise",
				help: "Checks the service state, the permissions and the Finder extension again, and rereads config.json if it changed on disk.",
				caption: "Recheck all") {
				model.refreshAll()
			}
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 10)
	}
}

// Problems with the file itself, shown above every pane.
struct ConfigBanners: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var config: ConfigDocument

	var body: some View {
		VStack(spacing: 8) {
			if let error = config.loadError {
				Banner(badge: .bad, title: "The config file cannot be edited", detail: error) {
					DVButton("Open in Editor", systemImage: "doc.text", placement: .trailing,
						help: "Opens config.json in your default editor for JSON files.",
						caption: "Fix it by hand") {
						NSWorkspace.shared.open(URL(fileURLWithPath: configPath))
					}
					DVButton("Reload", systemImage: "arrow.clockwise", placement: .trailing,
						help: "Reads config.json again after you fixed it.",
						caption: "Read again") {
						config.load()
					}
				}
			}
			if config.externalChange {
				Banner(badge: .warning, title: "config.json changed on disk",
					detail: "Another program saved the file while you have unsaved changes here. Choose which version to keep.") {
					DVButton("Reload from Disk", systemImage: "arrow.down.doc", placement: .trailing,
						help: "Discards your unsaved changes here and loads the file as it is on disk now.",
						caption: "Discard mine") {
						config.load()
					}
					DVButton("Keep Mine and Save", systemImage: "square.and.arrow.down", placement: .trailing,
						help: "Saves your version over the file on disk. The other program's changes are lost.",
						caption: "Overwrite disk") {
						model.save(force: true)
					}
				}
			}
			if config.fileMissing {
				Banner(badge: .warning, title: "No config file yet",
					detail: "\(configPath) does not exist. The defaults are shown; Save creates the file.")
			}
		}
		.padding(.horizontal, 16)
		.padding(.top, config.loadError != nil || config.externalChange || config.fileMissing ? 10 : 0)
	}
}

// Unsaved changes, validation errors, and whether dvdaemon applied the last save.
struct SaveBar: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var config: ConfigDocument

	private var status: (badge: Badge, text: String) {
		if let error = config.saveError {
			return (.bad, error)
		}
		if let first = config.validation.errors.first {
			let more = config.validation.errors.count > 1 ? " (+\(config.validation.errors.count - 1) more)" : ""
			return (.bad, "Cannot save: \(first)\(more)")
		}
		if config.isDirty || config.fileMissing {
			return (.warning, "Unsaved changes. dvdaemon applies them about a second after you save.")
		}
		switch config.applyState {
		case .none: return (.ok, "Saved.")
		case .waiting: return (.unknown, "Saved. Waiting for dvdaemon to apply it...")
		case .applied(let warnings):
			return warnings == 0 ? (.ok, "Saved and applied by dvdaemon.")
				: (.warning, "Saved and applied by dvdaemon with \(warnings) warning(s); see Diagnostics.")
		case .rejected(let reason): return (.bad, "Saved, but dvdaemon rejected it: \(reason). It keeps the previous settings.")
		case .daemonOff: return (.warning, "Saved. DVDaemon is off, so it applies when you turn it on.")
		case .noAnswer: return (.warning, "Saved. dvdaemon did not confirm it; check the error log.")
		}
	}

	var body: some View {
		HStack(spacing: 12) {
			BadgeView(badge: status.badge)
			Text(status.text)
				.font(.callout)
				.lineLimit(3)
				.help(config.validation.errors.joined(separator: "\n"))
			Spacer(minLength: 8)
			if config.isDirty {
				DVButton("Revert", systemImage: "arrow.uturn.backward",
					help: "Throws away the changes made here since the last save.",
					caption: "Undo all edits") {
					config.revert()
				}
			}
			if config.isDirty || config.fileMissing {
				DVButton("Save", systemImage: "square.and.arrow.down", prominent: true,
					shortcut: KeyboardShortcut("s", modifiers: .command),
					help: "Writes config.json (Cmd+S). Only the settings you changed are touched; unknown keys and the layout of the file are kept.",
					caption: "Cmd+S") {
					model.save()
				}
				.disabled(!config.canSave)
			}
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 8)
		.background(.bar)
	}
}
