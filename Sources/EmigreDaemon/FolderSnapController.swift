// Role: FolderSnap. While an Open or Save dialog is in front, a click on a Finder
//	window (or a row of a small floating panel) sends the dialog to that folder.

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import EmigreShared

/// One open Finder window, as Finder reports it.
struct FinderWindowInfo: Equatable {
	/// The window title.
	var name: String
	/// The POSIX path of the folder it shows; empty for views such as Recents.
	var path: String
	/// The window frame in global screen coordinates (origin top left), the
	/// same space as CGEvent locations and CGWindowList bounds.
	var bounds: CGRect
}

/// The Open or Save dialog that FolderSnap is attached to.
struct FileDialogInfo: Equatable {
	/// The process that owns the dialog (the front app).
	var pid: pid_t
	/// The dialog frame in global screen coordinates (origin top left).
	var frame: CGRect
}

/// Watches for Open and Save dialogs and snaps them to Finder folders.
///
/// Detection polls the Accessibility tree of the front app twice a second
/// instead of observing it, because AXObserver needs one observer per app and
/// the polling cost is a handful of attribute reads. Finder windows are read
/// with AppleScript off the main thread and cached, so the event tap callback
/// only does arithmetic and one CGWindowList call. All state lives on the main
/// thread, like every other event handler.
final class FolderSnapController: EventHandler {
	let eventTypes: [CGEventType] = [.leftMouseDown, .leftMouseUp]

	private var config = FolderSnapConfig()
	private var timer: Timer?
	private var dialog: FileDialogInfo?
	private var finderWindows: [FinderWindowInfo] = []
	private var lastFinderRefresh = Date.distantPast
	private var refreshingFinder = false
	// The mouse-up that belongs to a swallowed mouse-down is swallowed too, or
	// Finder would receive an unpaired click.
	private var swallowNextMouseUp = false
	private let finderQueue = DispatchQueue(label: "com.donveca.Emigre.folderSnap", qos: .userInitiated)
	private lazy var hud = FolderSnapHUD { [weak self] path in self?.snap(to: path) }

	private static let finderBundleID = "com.apple.finder"
	// Lists visible Finder windows front to back. "target as alias" fails for
	// views that are not folders (Recents, AirDrop), which then report "".
	private static let finderScript = """
	tell application "Finder"
		set out to ""
		repeat with w in (every Finder window)
			try
				if not (collapsed of w) then
					set p to ""
					try
						set p to POSIX path of (target of w as alias)
					end try
					set b to bounds of w
					set out to out & (name of w) & tab & p & tab & (item 1 of b) & tab & (item 2 of b) & tab & (item 3 of b) & tab & (item 4 of b) & linefeed
				end if
			end try
		end repeat
		return out
	end tell
	"""

	/// Takes the folderSnap section of a new config and starts or stops polling.
	/// - Parameter appConfig: The validated configuration just loaded.
	func apply(_ appConfig: AppConfig) {
		config = appConfig.folderSnap
		if config.enabled {
			if timer == nil {
				let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
				// Common modes, so polling continues while menus or modal panels run.
				RunLoop.main.add(timer, forMode: .common)
				self.timer = timer
			}
		} else {
			timer?.invalidate()
			timer = nil
			setDialog(nil)
		}
	}

	/// Forgets a half-finished click after the tap was interrupted.
	func reset() {
		swallowNextMouseUp = false
	}

	// MARK: Event tap

	/// Swallows a click on a Finder window while a dialog is open and snaps the
	/// dialog to that window's folder instead.
	/// - Parameters:
	///   - type: `.leftMouseDown` or `.leftMouseUp`.
	///   - event: The mouse event.
	/// - Returns: true to swallow the event.
	func handle(type: CGEventType, event: CGEvent) -> Bool {
		if type == .leftMouseUp {
			let swallow = swallowNextMouseUp
			swallowNextMouseUp = false
			return swallow
		}
		guard config.enabled, config.clickFinderWindowToJump, let dialog = dialog else { return false }
		let point = event.location
		// Clicks inside the dialog or the HUD are the user's own work there.
		if dialog.frame.contains(point) || hud.globalFrame?.contains(point) == true {
			return false
		}
		guard let target = finderWindow(at: point) else { return false }
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory),
			isDirectory.boolValue else { return false }
		swallowNextMouseUp = true
		// Never navigate inside the tap callback: it would hold up all input.
		DispatchQueue.main.async { [weak self] in self?.snap(to: target.path) }
		return true
	}

	/// Finds the Finder window under a point, if it is the topmost window there.
	/// - Parameter point: A location in global coordinates (origin top left).
	/// - Returns: The cached Finder window with a folder path, or nil.
	private func finderWindow(at point: CGPoint) -> FinderWindowInfo? {
		// The topmost normal window decides: a Finder window hidden behind the
		// front app must not react to a click on the app.
		guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
			kCGNullWindowID) as? [[String: Any]] else { return nil }
		for info in list {
			guard (info[kCGWindowLayer as String] as? Int) == 0,
				let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
				let bounds = CGRect(dictionaryRepresentation: boundsInfo), bounds.contains(point) else { continue }
			guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
				NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == Self.finderBundleID else { return nil }
			// Finder reports front to back, so the first match is the visible one.
			return finderWindows.first { !$0.path.isEmpty && $0.bounds.insetBy(dx: -2, dy: -2).contains(point) }
		}
		return nil
	}

	// MARK: Dialog detection

	/// Looks for an Open or Save dialog in the front app and updates the HUD.
	private func poll() {
		guard config.enabled, AXIsProcessTrusted(),
			let app = NSWorkspace.shared.frontmostApplication,
			let bundleID = app.bundleIdentifier,
			// Emigre's own dialogs and Finder itself are never snapped.
			bundleID != appBundleID, bundleID != Self.finderBundleID,
			!config.excludedBundleIds.contains(bundleID) else {
			setDialog(nil)
			return
		}
		setDialog(Self.findFileDialog(pid: app.processIdentifier))
		if dialog != nil && Date().timeIntervalSince(lastFinderRefresh) > 2 {
			refreshFinderWindows()
		}
	}

	/// Records the current dialog and shows or hides the HUD to match.
	/// - Parameter new: The dialog now in front, or nil if there is none.
	private func setDialog(_ new: FileDialogInfo?) {
		let appeared = dialog == nil && new != nil
		dialog = new
		if appeared {
			// Fresh Finder state for each dialog, so the HUD is right at once.
			lastFinderRefresh = .distantPast
			refreshFinderWindows()
		}
		if let new = new, config.showFloatingHud {
			hud.show(beside: new.frame, finderWindows: finderWindows)
		} else {
			hud.hide()
		}
	}

	/// Finds a visible Open or Save panel among the app's windows and sheets.
	/// - Parameter pid: The front app.
	/// - Returns: The dialog and its frame, or nil if none is open.
	private static func findFileDialog(pid: pid_t) -> FileDialogInfo? {
		let app = AXUIElementCreateApplication(pid)
		// A hung app must not stall the main thread for long.
		AXUIElementSetMessagingTimeout(app, 0.25)
		for window in elements(app, kAXWindowsAttribute) {
			if isFileDialog(window), let frame = frame(of: window) {
				return FileDialogInfo(pid: pid, frame: frame)
			}
			// Sheets are children of the window they are attached to.
			for child in elements(window, kAXChildrenAttribute) where string(child, kAXRoleAttribute) == "AXSheet" {
				if isFileDialog(child), let frame = frame(of: child) {
					return FileDialogInfo(pid: pid, frame: frame)
				}
			}
		}
		return nil
	}

	/// Tells an NSOpenPanel or NSSavePanel from other windows.
	///
	/// AppKit marks its panels with the identifiers "open-panel" and
	/// "save-panel". Other toolkits do not, so a sheet or dialog that holds a
	/// file browser (outline, column browser) is accepted as well; a plain
	/// window with an outline (an IDE, Mail) is not, because it is neither.
	/// - Parameter element: A window or sheet.
	/// - Returns: true if it looks like an Open or Save dialog.
	private static func isFileDialog(_ element: AXUIElement) -> Bool {
		let identifier = string(element, kAXIdentifierAttribute) ?? ""
		if identifier == "open-panel" || identifier == "save-panel" {
			return true
		}
		let role = string(element, kAXRoleAttribute)
		let subrole = string(element, kAXSubroleAttribute)
		guard role == "AXSheet" || subrole == "AXDialog" else { return false }
		var budget = 400
		return containsFileBrowser(element, depth: 0, budget: &budget)
	}

	/// Searches a subtree for the list views a file dialog uses.
	/// - Parameters:
	///   - element: Where to start.
	///   - depth: The current depth; the search stops at 8 levels.
	///   - budget: How many more elements may be read; keeps a huge window cheap.
	/// - Returns: true if an AXOutline or AXBrowser was found.
	private static func containsFileBrowser(_ element: AXUIElement, depth: Int, budget: inout Int) -> Bool {
		guard depth < 8, budget > 0 else { return false }
		for child in elements(element, kAXChildrenAttribute) {
			budget -= 1
			if budget <= 0 { return false }
			let role = string(child, kAXRoleAttribute)
			if role == "AXOutline" || role == "AXBrowser" {
				return true
			}
			if containsFileBrowser(child, depth: depth + 1, budget: &budget) {
				return true
			}
		}
		return false
	}

	/// - Parameters:
	///   - element: Any element.
	///   - attribute: An attribute holding an array of elements.
	/// - Returns: The elements, or an empty list.
	private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
		var value: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
		return value as? [AXUIElement] ?? []
	}

	/// - Parameters:
	///   - element: Any element.
	///   - attribute: An attribute holding a string.
	/// - Returns: The string, or nil.
	private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
		var value: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
		return value as? String
	}

	/// Reads AXPosition and AXSize.
	/// - Parameter element: A window or sheet.
	/// - Returns: Its frame in global coordinates (origin top left), or nil.
	private static func frame(of element: AXUIElement) -> CGRect? {
		var positionValue: CFTypeRef?
		var sizeValue: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
			AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
			let positionRef = positionValue, let sizeRef = sizeValue,
			CFGetTypeID(positionRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
		var position = CGPoint.zero
		var size = CGSize.zero
		AXValueGetValue(positionRef as! AXValue, .cgPoint, &position)
		AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
		return CGRect(origin: position, size: size)
	}

	// MARK: Finder windows

	/// Re-reads the Finder windows in the background and updates the cache and HUD.
	private func refreshFinderWindows() {
		guard !refreshingFinder else { return }
		lastFinderRefresh = Date()
		// Asking a Finder that is not running would launch it.
		guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.finderBundleID).isEmpty else {
			finderWindows = []
			return
		}
		refreshingFinder = true
		finderQueue.async {
			let windows = Self.readFinderWindows()
			DispatchQueue.main.async {
				self.refreshingFinder = false
				guard let windows = windows else { return }
				self.finderWindows = windows
				if let dialog = self.dialog, self.config.showFloatingHud {
					self.hud.show(beside: dialog.frame, finderWindows: windows)
				}
			}
		}
	}

	/// Runs the Finder script with osascript. Blocks, so call it off the main
	/// thread: the first run may wait for the Automation permission prompt.
	/// - Returns: The windows front to back, or nil if Finder could not be asked.
	private static func readFinderWindows() -> [FinderWindowInfo]? {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
		process.arguments = ["-e", finderScript]
		let output = Pipe()
		process.standardOutput = output
		process.standardError = FileHandle.nullDevice
		process.standardInput = FileHandle.nullDevice
		do {
			try process.run()
		} catch {
			log("warning: folderSnap: cannot run osascript: \(error.localizedDescription)")
			return nil
		}
		let data = output.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		guard process.terminationStatus == 0 else {
			log("warning: folderSnap: cannot list Finder windows; check Privacy & Security > Automation")
			return nil
		}
		return String(decoding: data, as: UTF8.self).split(whereSeparator: { $0 == "\n" || $0 == "\r" })
			.compactMap { line -> FinderWindowInfo? in
				let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
				guard fields.count == 6, let left = Double(fields[2]), let top = Double(fields[3]),
					let right = Double(fields[4]), let bottom = Double(fields[5]) else { return nil }
				var path = fields[1]
				// Keep "/" but drop the slash Finder puts after every other folder.
				if path.count > 1 && path.hasSuffix("/") {
					path.removeLast()
				}
				return FinderWindowInfo(name: fields[0], path: path,
					bounds: CGRect(x: left, y: top, width: right - left, height: bottom - top))
			}
	}

	// MARK: Navigation

	/// Sends the front dialog to a folder through its Go to Folder sheet.
	///
	/// Cmd+Shift+G is the standard shortcut of every NSOpenPanel and
	/// NSSavePanel, so this works in any app without private API. The keys go
	/// to the annotated session tap, after Emigre's own tap, so the hotkeys
	/// never see them, and to whatever has focus, which stays the host app.
	/// - Parameter path: The folder to show.
	func snap(to path: String) {
		guard dialog != nil else { return }
		if verbose {
			log("folderSnap: \(path)")
		}
		postKey(CGKeyCode(kVK_ANSI_G), flags: [.maskCommand, .maskShift])
		// The sheet needs a moment to appear and focus its text field.
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
			self.enterPath(path)
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
				self.postKey(CGKeyCode(kVK_Return), flags: [])
			}
		}
	}

	/// Puts the path into the focused Go to Folder field: sets AXValue when the
	/// field allows it, otherwise selects all and types the path.
	/// - Parameter path: The folder path.
	private func enterPath(_ path: String) {
		let system = AXUIElementCreateSystemWide()
		var focused: CFTypeRef?
		if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
			let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() {
			let field = element as! AXUIElement
			let role = Self.string(field, kAXRoleAttribute)
			if role == "AXTextField" || role == "AXComboBox",
				AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, path as CFString) == .success {
				return
			}
		}
		postKey(CGKeyCode(kVK_ANSI_A), flags: .maskCommand)
		typeText(path)
	}

	/// Posts one key press with exactly the given modifiers.
	/// - Parameters:
	///   - key: The virtual key code.
	///   - flags: The modifiers; assigned, not added, so held keys do not leak in.
	private func postKey(_ key: CGKeyCode, flags: CGEventFlags) {
		let source = CGEventSource(stateID: .privateState)
		for down in [true, false] {
			guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
			event.flags = flags
			event.post(tap: .cgAnnotatedSessionEventTap)
		}
	}

	/// Types text as Unicode key events, independent of the keyboard layout.
	/// - Parameter text: The text to type.
	private func typeText(_ text: String) {
		let source = CGEventSource(stateID: .privateState)
		let units = Array(text.utf16)
		// Key events carry at most 20 UTF-16 units each.
		for start in stride(from: 0, to: units.count, by: 20) {
			var chunk = Array(units[start..<min(start + 20, units.count)])
			for down in [true, false] {
				guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
				event.flags = []
				event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
				event.post(tap: .cgAnnotatedSessionEventTap)
			}
		}
	}
}

/// The small floating list beside an Open or Save dialog.
///
/// A borderless, non-activating panel: clicking a row runs its action without
/// making the daemon the active app, so the dialog keeps focus and the keys
/// FolderSnap sends afterwards reach it.
final class FolderSnapHUD {
	private let choose: (String) -> Void
	private var panel: NSPanel?
	private var shownPaths: [String] = []
	// Row targets live here: NSButton does not retain its target.
	private var rows: [HUDRow] = []
	private static let width: CGFloat = 260

	/// - Parameter choose: Called with the folder path of a clicked row.
	init(choose: @escaping (String) -> Void) {
		self.choose = choose
	}

	/// The panel frame in global coordinates (origin top left), while visible.
	var globalFrame: CGRect? {
		guard let panel = panel, panel.isVisible else { return nil }
		return Self.toGlobal(panel.frame)
	}

	/// Shows or moves the HUD next to a dialog and refreshes its rows.
	/// - Parameters:
	///   - dialogFrame: The dialog frame in global coordinates (origin top left).
	///   - finderWindows: The Finder windows to list, front to back.
	func show(beside dialogFrame: CGRect, finderWindows: [FinderWindowInfo]) {
		let panel = self.panel ?? makePanel()
		self.panel = panel
		let folders = finderWindows.filter { !$0.path.isEmpty }
		let paths = folders.map { $0.path } + Self.quickLocations.map { $0.path }
		if paths != shownPaths || panel.contentView?.subviews.isEmpty != false {
			shownPaths = paths
			rebuild(panel, folders: folders)
		}
		panel.setFrame(placement(beside: dialogFrame, size: panel.frame.size), display: true)
		if !panel.isVisible {
			// A daemon with the "prohibited" policy may not show windows; the
			// accessory policy allows that and still keeps it out of the Dock.
			NSApp.setActivationPolicy(.accessory)
			panel.orderFrontRegardless()
		}
	}

	/// Hides the HUD and lets the daemon go back to having no windows at all.
	func hide() {
		guard let panel = panel, panel.isVisible else { return }
		panel.orderOut(nil)
		if !NSApp.windows.contains(where: { $0.isVisible }) {
			NSApp.setActivationPolicy(.prohibited)
		}
	}

	/// The fixed folders under the divider.
	private static var quickLocations: [(name: String, path: String)] {
		let home = realHomeDirectory()
		return [("Desktop", home + "/Desktop"), ("Downloads", home + "/Downloads"),
			("Documents", home + "/Documents"), ("Home", home)]
	}

	/// - Returns: A new, empty HUD panel.
	private func makePanel() -> NSPanel {
		let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
			styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
		panel.level = .floating
		panel.isFloatingPanel = true
		panel.hidesOnDeactivate = false
		panel.becomesKeyOnlyIfNeeded = true
		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.hasShadow = true
		panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
		return panel
	}

	/// Replaces the rows: Finder windows, a divider, then the quick locations.
	/// - Parameters:
	///   - panel: The HUD panel.
	///   - folders: Finder windows that show a folder.
	private func rebuild(_ panel: NSPanel, folders: [FinderWindowInfo]) {
		rows = []
		let stack = NSStackView()
		stack.orientation = .vertical
		stack.alignment = .leading
		stack.spacing = 2
		stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
		let title = NSTextField(labelWithString: "FolderSnap")
		title.font = .systemFont(ofSize: 11, weight: .semibold)
		title.textColor = .secondaryLabelColor
		stack.addArrangedSubview(title)
		if folders.isEmpty {
			let none = NSTextField(labelWithString: "No Finder windows open")
			none.font = .systemFont(ofSize: 11)
			none.textColor = .tertiaryLabelColor
			stack.addArrangedSubview(none)
		}
		for folder in folders {
			stack.addArrangedSubview(row(name: folder.name, detail: Self.abbreviatedParent(folder.path), path: folder.path))
		}
		let divider = NSBox()
		divider.boxType = .separator
		stack.addArrangedSubview(divider)
		divider.widthAnchor.constraint(equalToConstant: Self.width - 16).isActive = true
		for location in Self.quickLocations {
			stack.addArrangedSubview(row(name: location.name, detail: nil, path: location.path))
		}
		let background = NSVisualEffectView()
		background.material = .hudWindow
		background.state = .active
		background.wantsLayer = true
		background.layer?.cornerRadius = 10
		background.layer?.masksToBounds = true
		stack.translatesAutoresizingMaskIntoConstraints = false
		background.addSubview(stack)
		NSLayoutConstraint.activate([
			stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
			stack.topAnchor.constraint(equalTo: background.topAnchor),
			stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
			stack.widthAnchor.constraint(equalToConstant: Self.width)
		])
		panel.contentView = background
		let height = stack.fittingSize.height
		panel.setContentSize(NSSize(width: Self.width, height: height))
	}

	/// Builds one clickable row.
	/// - Parameters:
	///   - name: The folder name.
	///   - detail: The abbreviated parent path, or nil for quick locations.
	///   - path: The folder to snap to.
	/// - Returns: A borderless button showing the folder icon and text.
	private func row(name: String, detail: String?, path: String) -> NSButton {
		let target = HUDRow(path: path, choose: choose)
		rows.append(target)
		let button = NSButton(title: detail.map { "\(name)  (\($0))" } ?? name, target: target,
			action: #selector(HUDRow.click))
		button.isBordered = false
		button.alignment = .left
		button.lineBreakMode = .byTruncatingMiddle
		button.font = .systemFont(ofSize: 12)
		let icon = NSWorkspace.shared.icon(forFile: path)
		icon.size = NSSize(width: 16, height: 16)
		button.image = icon
		button.imagePosition = .imageLeading
		button.toolTip = path
		button.widthAnchor.constraint(equalToConstant: Self.width - 16).isActive = true
		return button
	}

	/// Places the panel at the dialog's right edge, or its left edge when there
	/// is no room on the right of the dialog's screen.
	/// - Parameters:
	///   - dialogFrame: The dialog frame in global coordinates (origin top left).
	///   - size: The panel size.
	/// - Returns: The panel frame in AppKit coordinates (origin bottom left).
	private func placement(beside dialogFrame: CGRect, size: NSSize) -> NSRect {
		let screen = NSScreen.screens.first { Self.toGlobal($0.frame).intersects(dialogFrame) } ?? NSScreen.main
		let visible = screen.map { Self.toGlobal($0.visibleFrame) } ?? dialogFrame
		var x = dialogFrame.maxX + 8
		if x + size.width > visible.maxX {
			x = dialogFrame.minX - 8 - size.width
		}
		let top = max(dialogFrame.minY, visible.minY)
		return Self.toAppKit(CGRect(x: x, y: top, width: size.width, height: size.height))
	}

	/// Converts an AppKit frame (origin bottom left of the main display) to the
	/// global top-left space that Accessibility and CGEvent use.
	/// - Parameter rect: A frame in AppKit coordinates.
	/// - Returns: The same frame in global coordinates.
	private static func toGlobal(_ rect: NSRect) -> CGRect {
		let height = NSScreen.screens.first?.frame.height ?? 0
		return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
	}

	/// The inverse of `toGlobal`.
	/// - Parameter rect: A frame in global coordinates.
	/// - Returns: The same frame in AppKit coordinates.
	private static func toAppKit(_ rect: CGRect) -> NSRect {
		let height = NSScreen.screens.first?.frame.height ?? 0
		return NSRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
	}

	/// - Parameter path: A folder path.
	/// - Returns: Its parent folder with the home folder shown as "~".
	private static func abbreviatedParent(_ path: String) -> String {
		let parent = (path as NSString).deletingLastPathComponent
		let home = realHomeDirectory()
		if parent == home { return "~" }
		return parent.hasPrefix(home + "/") ? "~" + parent.dropFirst(home.count) : parent
	}
}

/// The target of one HUD row's button.
private final class HUDRow: NSObject {
	private let path: String
	private let choose: (String) -> Void

	/// - Parameters:
	///   - path: The folder this row snaps to.
	///   - choose: Called with the path when the row is clicked.
	init(path: String, choose: @escaping (String) -> Void) {
		self.path = path
		self.choose = choose
	}

	/// Button action.
	/// - Parameter sender: The row's button.
	@objc func click(_ sender: NSButton) {
		choose(path)
	}
}
