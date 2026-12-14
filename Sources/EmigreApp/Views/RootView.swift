// Role: The window: sidebar, panes, save bar and the AppKit window styling.

import AppKit
import EmigreShared
import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
	case status, zoom, hotkeys, finder, folderSnap, displays, appearance, diagnostics

	var id: String { rawValue }

	/// The name in the sidebar and the pane header.
	var title: String {
		switch self {
		case .status: return "Status"
		case .zoom: return "Scroll Zoom"
		case .hotkeys: return "Hotkeys"
		case .finder: return "Finder Menu"
		case .folderSnap: return "FolderSnap"
		case .displays: return "Displays"
		case .appearance: return "Appearance"
		case .diagnostics: return "Diagnostics"
		}
	}

	/// The sidebar SF Symbol.
	var systemImage: String {
		switch self {
		case .status: return "heart.text.square"
		case .zoom: return "plus.magnifyingglass"
		case .hotkeys: return "command.square"
		case .finder: return "contextualmenu.and.cursorarrow"
		case .folderSnap: return "folder.badge.gearshape"
		case .displays: return "display.2"
		case .appearance: return "paintpalette"
		case .diagnostics: return "stethoscope"
		}
	}

	/// The small text under the sidebar item.
	var caption: String {
		switch self {
		case .status: return "Service and permissions"
		case .zoom: return "Control + scroll"
		case .hotkeys: return "Global shortcuts"
		case .finder: return "Right-click items"
		case .folderSnap: return "Open and Save dialogs"
		case .displays: return "After sleep and wake"
		case .appearance: return "Theme and colors"
		case .diagnostics: return "Logs and config file"
		}
	}

	/// The tooltip and the pane header description.
	var help: String {
		switch self {
		case .status: return "Turn Emigre on or off, restart or uninstall it, and check its permissions."
		case .zoom: return "Settings for zooming with Control + scroll wheel or trackpad."
		case .hotkeys: return "Built-in and custom global keyboard shortcuts."
		case .finder: return "What appears when you right-click empty space in a Finder window."
		case .folderSnap: return "Click any open Finder window (or pick from the floating menu) to point an active Open or Save dialog straight to that folder."
		case .displays: return "Bring back external displays that do not return after sleep."
		case .appearance: return "The color theme of this window, saved in config.json."
		case .diagnostics: return "Open the logs and the config file, and validate the config."
		}
	}

	/// The Cmd+number shortcut that opens the pane.
	var shortcut: KeyboardShortcut {
		let index = Pane.allCases.firstIndex(of: self)! + 1
		return KeyboardShortcut(KeyEquivalent(Character(String(index))), modifiers: .command)
	}

	/// Where the pane's own on/off switch lives in config.json, or nil if it has none.
	var switchPath: JSONPath? {
		switch self {
		case .zoom: return ["zoom", "enabled"]
		case .hotkeys: return ["hotkeys", "enabled"]
		case .finder: return ["finder", "enabled"]
		case .folderSnap: return ["folderSnap", "enabled"]
		case .displays: return ["displays", "redetectAfterWake"]
		case .status, .appearance, .diagnostics: return nil
		}
	}

	/// The label of the pane's switch.
	var switchTitle: String {
		switch self {
		case .zoom: return "Control + Scroll Zoom"
		case .hotkeys: return "Hotkeys"
		case .finder: return "Finder Context Menu"
		case .folderSnap: return "Enable FolderSnap for Open/Save dialogs"
		case .displays: return "Re-detect displays after wake"
		default: return ""
		}
	}

	/// The tooltip of the pane's switch.
	var switchHelp: String {
		switch self {
		case .zoom: return "When on, holding Control while scrolling sends Cmd+Plus or Cmd+Minus to the front app, so it zooms. When off, Control + scroll reaches apps unchanged. Written as zoom.enabled."
		case .hotkeys: return "Turns every hotkey below on or off at once; each keeps its own setting. When off, all their keys reach apps normally. Written as hotkeys.enabled."
		case .finder: return "Turns all Emigre items in the Finder menu on or off. The menu appears when you right-click empty space in a Finder window. Written as finder.enabled."
		case .folderSnap: return "Turns FolderSnap on or off. When on, an Open or Save dialog can be pointed at the folder of any open Finder window. Written as folderSnap.enabled."
		case .displays: return "When on, a display that was connected before sleep and is missing after wake is searched for every 5 seconds for 30 seconds, and the previous arrangement is restored. Written as displays.redetectAfterWake."
		default: return ""
		}
	}

	/// The caption of the pane's switch.
	var switchCaption: String {
		switch self {
		case .zoom: return "Zoom the front app with Control + scroll"
		case .hotkeys: return "All built-in and custom hotkeys"
		case .finder: return "Every item below; applies on the next right-click"
		case .folderSnap: return "Both options below"
		case .displays: return "Retries for 30 seconds"
		default: return ""
		}
	}
}

struct RootView: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var config: ConfigDocument
	@Environment(\.openWindow) private var openWindow

	/// The selected pane (Status if none).
	private var pane: Pane {
		model.pane ?? .status
	}

	/// Whether the selected pane's own switch is on; the pane is dimmed otherwise.
	private var paneOn: Bool {
		guard let path = pane.switchPath else { return true }
		return config.bool(path, true)
	}

	/// The sidebar, status header, banners, pane and save bar, with the theme applied.
	var body: some View {
		let theme = config.theme
		HStack(spacing: 0) {
			Sidebar()
			Rectangle().fill(theme.cardBorder).frame(width: 1)
			VStack(spacing: 0) {
				StatusHeader()
				DVDivider()
				// The status header above already introduces the Status pane.
				if pane != .status {
					PaneHeader(pane: pane)
					DVDivider()
				}
				ConfigBanners()
				detail
					.environment(\.paneEnabled, paneOn)
					.frame(maxWidth: .infinity, maxHeight: .infinity)
				if config.canEdit && (config.isDirty || config.fileMissing || config.applyState != .none) {
					DVDivider()
					SaveBar()
				}
			}
			.background(theme.window)
		}
		.environment(\.theme, theme)
		.preferredColorScheme(theme.scheme)
		.tint(theme.accent)
		.background(WindowStyler(theme: theme))
		.toolbar(removing: .sidebarToggle)
		.navigationTitle("Emigre")
		.onAppear {
			model.reopenWindow = { openWindow(id: "main") }
			model.refreshAll()
		}
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			model.refreshAll()
		}
	}

	/// The selected pane's view.
	@ViewBuilder
	private var detail: some View {
		switch pane {
		case .status: StatusView()
		case .zoom: ZoomView()
		case .hotkeys: HotkeysView()
		case .finder: FinderMenuView()
		case .folderSnap: FolderSnapView()
		case .displays: DisplaysView()
		case .appearance: AppearanceView()
		case .diagnostics: DiagnosticsView()
		}
	}
}

// The pane list: a fixed column that always starts below the titlebar.
private struct Sidebar: View {
	@EnvironmentObject private var model: AppModel
	@Environment(\.theme) private var theme

	/// The pane list.
	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			ForEach(Pane.allCases) { item in
				DVSidebarButton(item.title, systemImage: item.systemImage, selected: (model.pane ?? .status) == item,
					shortcut: item.shortcut,
					help: item.help + " (Cmd+\(Pane.allCases.firstIndex(of: item)! + 1))",
					caption: item.caption) {
					model.pane = item
				}
			}
			Spacer(minLength: 12)
			Text("Emigre \(emigreVersion)")
				.font(.caption)
				.foregroundStyle(theme.secondaryText)
				.padding(.leading, 12)
		}
		.padding(10)
		.frame(width: 220)
		.frame(maxHeight: .infinity, alignment: .top)
		.background(theme.sidebar)
	}
}

// The pane's title and, for the editors, its own on/off switch. It sits above
// the scrolling content, so it is never clipped and never dimmed.
private struct PaneHeader: View {
	let pane: Pane
	@EnvironmentObject private var config: ConfigDocument
	@Environment(\.theme) private var theme

	/// The pane title, description and its own switch, if it has one.
	var body: some View {
		HStack(alignment: .center, spacing: 16) {
			Image(systemName: pane.systemImage)
				.font(.system(size: 22, weight: .medium))
				.foregroundStyle(theme.accent)
				.frame(width: 30)
			VStack(alignment: .leading, spacing: 2) {
				Text(pane.title).font(.title2.weight(.semibold)).foregroundStyle(theme.primaryText)
				Hint(pane.help)
			}
			Spacer(minLength: 12)
			if let path = pane.switchPath {
				DVToggle(pane.switchTitle, isOn: config.boolBinding(path) { true },
					help: pane.switchHelp, caption: pane.switchCaption)
					.frame(maxWidth: 340)
					.disabled(!config.canEdit)
			}
		}
		.padding(.horizontal, 24)
		.padding(.vertical, 12)
		.background(theme.window)
	}
}

/// Applies theme.scheme to the AppKit side. SwiftUI's preferredColorScheme and
/// NSAppearance are separate: the first drives SwiftUI-drawn control labels,
/// the second drives the window frame, sheets and alerts. Both must follow the
/// theme or one of them keeps the system look.
private struct WindowStyler: NSViewRepresentable {
	let theme: Theme

	/// Creates the helper view.
	///
	/// - Parameter context: The representable context.
	/// - Returns: An invisible view that reaches the window.
	func makeNSView(context: Context) -> StylerView {
		StylerView()
	}

	/// Pushes the theme to the window whenever it changes.
	/// - Parameters:
	///   - view: The helper view.
	///   - context: The representable context.
	func updateNSView(_ view: StylerView, context: Context) {
		view.color = theme.windowNSColor
		view.appearanceName = theme.scheme.map { $0 == .dark ? .darkAqua : .aqua }
		view.apply()
	}
}

private final class StylerView: NSView {
	var color: NSColor = .windowBackgroundColor
	var appearanceName: NSAppearance.Name?

	/// Applies the styling as soon as the window exists.
	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		apply()
	}

	/// Sets the app and window appearance, then the titlebar and canvas color.
	/// NSApp.appearance is set too so alerts and sheets match the theme.
	func apply() {
		let appearance = appearanceName.flatMap(NSAppearance.init(named:))
		NSApp.appearance = appearance
		guard let window = window else { return }
		window.styleMask.remove(.fullSizeContentView)
		window.titlebarAppearsTransparent = true
		window.titleVisibility = .visible
		window.appearance = appearance
		window.backgroundColor = color
	}
}

// Shown on every pane: state, the master switch, Restart and Refresh.
struct StatusHeader: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var daemon: DaemonController
	@EnvironmentObject private var health: HealthMonitor
	@Environment(\.theme) private var theme

	/// The header status: running, off or not installed.
	private var badge: Badge {
		switch daemon.state {
		case .running: return health.status?.tap == .running || health.status == nil ? .ok : .warning
		case .loaded: return .ok
		case .disabled, .stopped: return .warning
		case .notInstalled: return .bad
		case .unknown: return .unknown
		}
	}

	/// The master switch, Restart and Refresh.
	var body: some View {
		HStack(alignment: .center, spacing: 16) {
			BadgeView(badge: badge)
			VStack(alignment: .leading, spacing: 2) {
				Text("Emigre is \(daemon.state.title.lowercased())").font(.headline).foregroundStyle(theme.primaryText)
				Text(daemon.busy ?? daemon.state.summary)
					.font(.caption)
					.foregroundStyle(theme.secondaryText)
			}
			.lineLimit(1)
			.help(daemon.state.detail)
			Spacer(minLength: 8)
			if daemon.busy != nil || health.refreshing {
				ProgressView().controlSize(.small)
			}
			DVToggle("Enabled",
				isOn: Binding(get: { daemon.state.isOn }, set: { model.setEnabled($0) }),
				help: "On: launchctl enable + bootstrap starts EmigreDaemon and the Finder extension. Off: launchctl disable + bootout stops both and keeps them off across restarts. Nothing is uninstalled and permissions are kept.",
				caption: "Master switch")
				.fixedSize()
				.disabled(daemon.busy != nil || daemon.state == .notInstalled || daemon.state == .unknown)
			DVButton("Restart", systemImage: "arrow.triangle.2.circlepath",
				help: "Restarts EmigreDaemon now (launchctl kickstart -k). Use it after granting Input Monitoring.",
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
		.padding(.horizontal, 24)
		.padding(.vertical, 10)
		.background(theme.sidebar)
	}
}

// Problems with the file itself, shown above every pane.
struct ConfigBanners: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var config: ConfigDocument

	/// Banners for a broken file, an external change or a save error.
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
		.padding(.horizontal, 24)
		.padding(.top, config.loadError != nil || config.externalChange || config.fileMissing ? 10 : 0)
	}
}

// Unsaved changes, validation errors, and whether EmigreDaemon applied the last save.
struct SaveBar: View {
	@EnvironmentObject private var model: AppModel
	@EnvironmentObject private var config: ConfigDocument
	@Environment(\.theme) private var theme

	/// The save bar text and badge for the current apply state.
	private var status: (badge: Badge, text: String) {
		if let error = config.saveError {
			return (.bad, error)
		}
		if let first = config.validation.errors.first {
			let more = config.validation.errors.count > 1 ? " (+\(config.validation.errors.count - 1) more)" : ""
			return (.bad, "Cannot save: \(first)\(more)")
		}
		if config.isDirty || config.fileMissing {
			return (.warning, "Unsaved changes. EmigreDaemon applies them about a second after you save.")
		}
		switch config.applyState {
		case .none: return (.ok, "Saved.")
		case .waiting: return (.unknown, "Saved. Waiting for EmigreDaemon to apply it...")
		case .applied(let warnings):
			return warnings == 0 ? (.ok, "Saved and applied by EmigreDaemon.")
				: (.warning, "Saved and applied by EmigreDaemon with \(warnings) warning(s); see Diagnostics.")
		case .rejected(let reason): return (.bad, "Saved, but EmigreDaemon rejected it: \(reason). It keeps the previous settings.")
		case .daemonOff: return (.warning, "Saved. Emigre is off, so it applies when you turn it on.")
		case .noAnswer: return (.warning, "Saved. EmigreDaemon did not confirm it; check the error log.")
		}
	}

	/// The Save and Revert buttons with the apply status.
	var body: some View {
		HStack(spacing: 12) {
			BadgeView(badge: status.badge)
			Text(status.text)
				.font(.callout)
				.foregroundStyle(theme.primaryText)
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
					help: "Writes config.json (Cmd+S). Only the settings you changed are touched; unknown keys and the layout of the file are kept.",
					caption: "Cmd+S") {
					model.save()
				}
				.disabled(!config.canSave)
			}
		}
		.padding(.horizontal, 24)
		.padding(.vertical, 8)
		.background(theme.sidebar)
	}
}
