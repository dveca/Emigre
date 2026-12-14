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
	// Set when a dialog appears, so the next Finder list is logged even if unchanged.
	private var dialogJustAppeared = false
	// The mouse-up that belongs to a swallowed mouse-down is swallowed too, or
	// Finder would receive an unpaired click.
	private var swallowNextMouseUp = false
	private let finderQueue = DispatchQueue(label: "com.donveca.Emigre.folderSnap", qos: .userInitiated)
	private lazy var hud = FolderSnapHUD { [weak self] path in self?.snap(to: path) }

	private static let finderBundleID = "com.apple.finder"
	// Lists visible Finder windows front to back. Windows are addressed by
	// index: in "repeat with w in every Finder window", w is the reference
	// "item N of every Finder window", and Finder resolves "item" to a file
	// inside the window, so every property read failed (and the try hid it).
	// "target as alias" fails for views that are not folders (Recents,
	// AirDrop), which then report "".
	private static let finderScript = """
	tell application "Finder"
		set out to ""
		repeat with i from 1 to (count Finder windows)
			try
				set w to Finder window i
				if not (collapsed of w) then
					set p to ""
					try
						set p to POSIX path of ((target of w) as alias)
					end try
					set b to bounds of w
					set out to out & (name of w) & tab & p & tab & ((item 1 of b) as text) & tab & ((item 2 of b) as text) & tab & ((item 3 of b) as text) & tab & ((item 4 of b) as text) & linefeed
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
		guard let target = finderWindow(at: point) else {
			// Rare (only while a dialog is open), so always logged.
			log("folderSnap: click at \(Int(point.x)),\(Int(point.y)) missed (no Finder folder window on top; \(finderWindows.count) cached)")
			return false
		}
		var isDirectory: ObjCBool = false
		guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory),
			isDirectory.boolValue else {
			log("folderSnap: click hit \"\(target.name)\" but \(target.path) is not a folder")
			return false
		}
		log("folderSnap: click hit Finder window \"\(target.name)\" -> \(target.path)")
		// Leave the click alone rather than swallow it and then type nothing.
		if WakeGuard.suppresses("a dialog snap") {
			return false
		}
		swallowNextMouseUp = true
		// Never navigate inside the tap callback: it would hold up all input.
		DispatchQueue.main.async { [weak self] in self?.snap(to: target.path) }
		return true
	}

	/// - Parameters:
	///   - a: A frame.
	///   - b: Another frame.
	/// - Returns: The sum of the corner offsets, a rough measure of how alike they are.
	private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
		abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.maxX - b.maxX) + abs(a.maxY - b.maxY)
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
			if let hit = finderWindows.first(where: { !$0.path.isEmpty && $0.bounds.insetBy(dx: -2, dy: -2).contains(point) }) {
				return hit
			}
			// AppleScript bounds can differ from the window server's (title bar,
			// toolbar, a window still moving), so fall back to the cached window
			// whose bounds are closest to the clicked window's.
			return finderWindows.filter { !$0.path.isEmpty }
				.min { Self.distance($0.bounds, bounds) < Self.distance($1.bounds, bounds) }
				.flatMap { Self.distance($0.bounds, bounds) < 80 ? $0 : nil }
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
		let pid = app.processIdentifier
		// The Accessibility tree first: it gives the exact sheet frame. Sandboxed
		// apps (CotEditor, most App Store apps) show a panel drawn by the
		// openAndSavePanelService process, whose tree may not be reachable from
		// the host, so the service's on-screen windows are the fallback.
		setDialog(Self.findFileDialog(pid: pid) ?? Self.findServicePanel(hostPID: pid))
		if dialog != nil && Date().timeIntervalSince(lastFinderRefresh) > 2 {
			refreshFinderWindows()
		}
	}

	/// Records the current dialog and shows or hides the HUD to match.
	/// - Parameter new: The dialog now in front, or nil if there is none.
	private func setDialog(_ new: FileDialogInfo?) {
		let appeared = dialog == nil && new != nil
		if new != dialog && (new == nil) != (dialog == nil) {
			log(new.map { "folderSnap: dialog detected (pid \($0.pid), frame \(Self.describe($0.frame)))" }
				?? "folderSnap: dialog closed or no longer in front")
		}
		dialog = new
		if appeared {
			// Fresh Finder state for each dialog, so the HUD is right at once.
			lastFinderRefresh = .distantPast
			dialogJustAppeared = true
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
			// Sheets are listed under AXSheets on current macOS and under AXChildren
			// on older releases; both are read.
			let sheets = elements(window, "AXSheets")
				+ elements(window, kAXChildrenAttribute).filter { string($0, kAXRoleAttribute) == "AXSheet" }
			for child in sheets {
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
	/// "save-panel", but a panel hosted by the out-of-process panel service
	/// often shows only a remote view in the host's tree, and a collapsed Save
	/// sheet has no file list at all. So a sheet or dialog is accepted when any
	/// of these is found in it: a panel identifier, the Save As name field,
	/// a file list (outline or column browser), or a default button titled like
	/// an Open or Save button. A plain window is never accepted on a file list
	/// alone, so an IDE or Mail window is not mistaken for a dialog.
	/// - Parameter element: A window or sheet.
	/// - Returns: true if it looks like an Open or Save dialog.
	private static func isFileDialog(_ element: AXUIElement) -> Bool {
		let identifier = string(element, kAXIdentifierAttribute) ?? ""
		if panelIdentifiers.contains(identifier) {
			return true
		}
		let role = string(element, kAXRoleAttribute)
		let subrole = string(element, kAXSubroleAttribute)
		guard role == "AXSheet" || subrole == "AXDialog" else { return false }
		if let button = attributeElement(element, kAXDefaultButtonAttribute),
			let title = string(button, kAXTitleAttribute)?.lowercased(),
			dialogButtonTitles.contains(where: { title.hasPrefix($0) }) {
			return true
		}
		var budget = 1500
		return containsFileDialogMarker(element, depth: 0, budget: &budget)
	}

	/// Identifiers AppKit gives its panels and their key controls.
	private static let panelIdentifiers: Set<String> = ["open-panel", "save-panel", "saveAsNameTextField"]

	/// Default button titles of Open and Save panels (English; the other
	/// markers cover other languages).
	private static let dialogButtonTitles = ["open", "save", "choose", "export", "import", "select"]

	/// Searches a subtree for the controls a file dialog uses. The panel's
	/// tree is deep (split groups, scroll areas), so the limits are generous.
	/// - Parameters:
	///   - element: Where to start.
	///   - depth: The current depth; the search stops at 14 levels.
	///   - budget: How many more elements may be read; keeps a huge window cheap.
	/// - Returns: true if a panel identifier, outline or column browser was found.
	private static func containsFileDialogMarker(_ element: AXUIElement, depth: Int, budget: inout Int) -> Bool {
		guard depth < 14, budget > 0 else { return false }
		for child in elements(element, kAXChildrenAttribute) {
			budget -= 1
			if budget <= 0 { return false }
			let role = string(child, kAXRoleAttribute)
			if role == "AXOutline" || role == "AXBrowser" {
				return true
			}
			if let identifier = string(child, kAXIdentifierAttribute), panelIdentifiers.contains(identifier) {
				return true
			}
			if containsFileDialogMarker(child, depth: depth + 1, budget: &budget) {
				return true
			}
		}
		return false
	}

	/// Finds an on-screen window of the out-of-process Open/Save panel service
	/// that sits over one of the front app's windows.
	///
	/// Uses CGWindowList, which needs no extra permission for owner and bounds,
	/// and is in the same top-left coordinate space as clicks.
	/// - Parameter hostPID: The front app.
	/// - Returns: The panel and its frame, or nil if no service window is showing.
	private static func findServicePanel(hostPID: pid_t) -> FileDialogInfo? {
		guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
			kCGNullWindowID) as? [[String: Any]] else { return nil }
		var hostFrames: [CGRect] = []
		var serviceFrames: [CGRect] = []
		for info in list {
			guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
				let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
				let bounds = CGRect(dictionaryRepresentation: boundsInfo),
				bounds.width > 100, bounds.height > 100 else { continue }
			if pid == hostPID && (info[kCGWindowLayer as String] as? Int) == 0 {
				hostFrames.append(bounds)
			} else if NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?
				.hasPrefix(panelServiceBundleID) == true {
				serviceFrames.append(bounds)
			}
		}
		// Each host app gets its own service process; the one whose window sits
		// on the host's window belongs to the front app.
		guard let frame = serviceFrames.first(where: { panel in hostFrames.contains { $0.intersects(panel) } }) else {
			return nil
		}
		return FileDialogInfo(pid: hostPID, frame: frame)
	}

	/// The bundle identifier of AppKit's out-of-process panel service.
	private static let panelServiceBundleID = "com.apple.appkit.xpc.openAndSavePanelService"

	/// - Parameters:
	///   - element: Any element.
	///   - attribute: An attribute holding one element.
	/// - Returns: The element, or nil.
	private static func attributeElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
		var value: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
			let found = value, CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
		return (found as! AXUIElement)
	}

	/// - Parameter rect: A frame.
	/// - Returns: The frame as "x,y wxh" for the log.
	private static func describe(_ rect: CGRect) -> String {
		"\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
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
				// Logged on every change and on the first read for each dialog, so
				// an empty list is visible in the log too.
				if windows != self.finderWindows || self.dialogJustAppeared {
					self.dialogJustAppeared = false
					log("folderSnap: \(windows.count) Finder window(s), \(windows.filter { !$0.path.isEmpty }.count) with a folder")
				}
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
	/// NSSavePanel, so this works in any app without private API. The path is
	/// written only into a Go to Folder field that is proven to have opened:
	/// writing it into whatever field has focus once replaced the Save As file
	/// name with the folder path when the shortcut had not taken effect.
	/// - Parameter path: The folder to show.
	func snap(to path: String) {
		guard let dialog = dialog, !snapping else { return }
		snapping = true
		log("folderSnap: snapping to \(path)")
		let host = NSRunningApplication(processIdentifier: dialog.pid)
		// The keys go to the focused app; make sure that is the dialog's host
		// (a click that started in another app may have moved focus).
		if host?.isActive != true {
			host?.activate()
		}
		waitUntil(timeout: 0.5, { host?.isActive == true }) { active in
			guard active else {
				self.finishSnap("warning: folderSnap: \(host?.localizedName ?? "the host app") did not come to the front; not snapping")
				return
			}
			let nameField = Self.focusedElement()
			let savedName = nameField.flatMap { Self.string($0, kAXValueAttribute) }
			self.openGoToFolder(attempt: 1, pid: dialog.pid, original: nameField) { field in
				guard let field = field else {
					self.restoreName(nameField, savedName)
					self.finishSnap("warning: folderSnap: the Go to Folder field did not open; the path was not typed")
					return
				}
				self.enterPath(path, into: field)
				// A short pause lets the field's autocompletion settle before Return.
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
					self.postKey(CGKeyCode(kVK_Return), flags: [])
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
						// Proof for the log that the file name survived the jump.
						let nameNow = nameField.flatMap { Self.string($0, kAXValueAttribute) }
						if let savedName = savedName, nameNow != nil, nameNow != savedName {
							self.restoreName(nameField, savedName)
							self.finishSnap("warning: folderSnap: file name changed from \"\(savedName)\" to \"\(nameNow ?? "")\"")
						} else {
							self.finishSnap("folderSnap: dialog sent to \(path)"
								+ (savedName.map { "; file name \"\($0)\" kept" } ?? ""))
						}
					}
				}
			}
		}
	}

	// True while a snap is in progress, so a second click cannot interleave keys.
	private var snapping = false

	/// Ends a snap and logs its outcome.
	/// - Parameter message: The log line.
	private func finishSnap(_ message: String) {
		snapping = false
		log(message)
	}

	/// Opens the dialog's Go to Folder field and waits for it to take focus.
	///
	/// Attempts 1 and 2 send Cmd+Shift+G (the first can be lost while the host
	/// is still finishing its activation). Some hosts take that shortcut for
	/// their own menu before an out-of-process panel sees it (CotEditor's Find
	/// Previous is Cmd+Shift+G), so attempt 3 moves focus to the dialog's file
	/// list through Accessibility and types "/", which opens Go to Folder in
	/// every Open/Save panel. "/" is typed only once focus has provably left
	/// the name field, so it can never land in the file name.
	/// - Parameters:
	///   - attempt: 1, 2 or 3.
	///   - pid: The dialog's host app.
	///   - original: The element that had focus before (the Save As field).
	///   - done: Called with the Go to Folder field, or nil if it never appeared.
	private func openGoToFolder(attempt: Int, pid: pid_t, original: AXUIElement?,
		done: @escaping (AXUIElement?) -> Void) {
		if attempt <= 2 {
			log("folderSnap: Cmd+Shift+G (attempt \(attempt))")
			postKey(CGKeyCode(kVK_ANSI_G), flags: [.maskCommand, .maskShift])
		} else {
			guard let list = Self.fileList(pid: pid),
				AXUIElementSetAttributeValue(list, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else {
				log("folderSnap: no file list to focus for the \"/\" fallback")
				done(nil)
				return
			}
			waitUntil(timeout: 0.4, { Self.focusLeftTextFields(original: original) }) { moved in
				guard moved else {
					log("folderSnap: focus stayed in a text field; not typing \"/\"")
					done(nil)
					return
				}
				log("folderSnap: typing \"/\" in the file list (attempt 3)")
				self.typeText("/")
				self.awaitGoToFolder(attempt: attempt, pid: pid, original: original, done: done)
			}
			return
		}
		awaitGoToFolder(attempt: attempt, pid: pid, original: original, done: done)
	}

	/// Waits for the Go to Folder field after an attempt, then moves on to the
	/// next attempt or gives up.
	/// - Parameters:
	///   - attempt: The attempt just made.
	///   - pid: The dialog's host app.
	///   - original: The element that had focus before the snap.
	///   - done: Called with the field, or nil after the last attempt.
	private func awaitGoToFolder(attempt: Int, pid: pid_t, original: AXUIElement?,
		done: @escaping (AXUIElement?) -> Void) {
		var found: AXUIElement?
		waitUntil(timeout: 0.6, {
			found = Self.goToFolderField(original: original)
			return found != nil
		}) { ok in
			if ok {
				done(found)
				return
			}
			let focus = Self.focusedElement()
			log("folderSnap: no Go to Folder field after attempt \(attempt) (focus: "
				+ "\(focus.flatMap { Self.string($0, kAXRoleAttribute) } ?? "none") "
				+ "\(focus.flatMap { Self.string($0, kAXIdentifierAttribute) } ?? ""))")
			guard attempt < 3 else {
				done(nil)
				return
			}
			// A short pause before the next attempt.
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
				self.openGoToFolder(attempt: attempt + 1, pid: pid, original: original, done: done)
			}
		}
	}

	/// - Parameter original: The element that had focus before the snap.
	/// - Returns: true if focus is now on something that is not a text field,
	///   so typed characters cannot reach the file name.
	private static func focusLeftTextFields(original: AXUIElement?) -> Bool {
		guard let focus = focusedElement() else { return false }
		if let original = original, CFEqual(focus, original) { return false }
		let role = string(focus, kAXRoleAttribute)
		return role != "AXTextField" && role != "AXComboBox" && role != "AXTextArea"
	}

	/// Finds the file list (outline or column browser) of the open dialog.
	/// - Parameter pid: The dialog's host app.
	/// - Returns: The list, or nil (a collapsed Save sheet has none).
	private static func fileList(pid: pid_t) -> AXUIElement? {
		let app = AXUIElementCreateApplication(pid)
		AXUIElementSetMessagingTimeout(app, 0.25)
		for window in elements(app, kAXWindowsAttribute) {
			let candidates = [window] + elements(window, "AXSheets")
				+ elements(window, kAXChildrenAttribute).filter { string($0, kAXRoleAttribute) == "AXSheet" }
			for candidate in candidates where isFileDialog(candidate) {
				var budget = 1500
				if let list = firstElement(in: candidate, roles: ["AXOutline", "AXBrowser"], depth: 0, budget: &budget) {
					return list
				}
			}
		}
		return nil
	}

	/// Depth-first search for the first element with one of the given roles.
	/// - Parameters:
	///   - element: Where to start.
	///   - roles: The roles to look for.
	///   - depth: The current depth; the search stops at 14 levels.
	///   - budget: How many more elements may be read.
	/// - Returns: The element, or nil.
	private static func firstElement(in element: AXUIElement, roles: Set<String>, depth: Int,
		budget: inout Int) -> AXUIElement? {
		guard depth < 14, budget > 0 else { return nil }
		for child in elements(element, kAXChildrenAttribute) {
			budget -= 1
			if budget <= 0 { return nil }
			if let role = string(child, kAXRoleAttribute), roles.contains(role) {
				return child
			}
			if let found = firstElement(in: child, roles: roles, depth: depth + 1, budget: &budget) {
				return found
			}
		}
		return nil
	}

	/// Puts the file name back if anything changed it during a snap.
	/// - Parameters:
	///   - field: The Save As field (the element focused when the snap began).
	///   - name: Its text then.
	private func restoreName(_ field: AXUIElement?, _ name: String?) {
		guard let field = field, let name = name, Self.string(field, kAXValueAttribute) != name else { return }
		let ok = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, name as CFString) == .success
		log("folderSnap: file name restored to \"\(name)\"" + (ok ? "" : " FAILED"))
	}

	/// Polls a condition on the main thread every 40 ms.
	/// - Parameters:
	///   - timeout: Seconds to keep trying.
	///   - condition: Checked on each tick.
	///   - done: Called once with true as soon as the condition holds, or false at the timeout.
	private func waitUntil(timeout: TimeInterval, _ condition: @escaping () -> Bool, done: @escaping (Bool) -> Void) {
		let deadline = Date().addingTimeInterval(timeout)
		func tick() {
			if condition() {
				done(true)
			} else if Date() >= deadline {
				done(false)
			} else {
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: tick)
			}
		}
		tick()
	}

	/// - Returns: The element that has keyboard focus system wide, or nil.
	private static func focusedElement() -> AXUIElement? {
		var focused: CFTypeRef?
		guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString,
			&focused) == .success, let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
		return (element as! AXUIElement)
	}

	/// The Go to Folder field, if it has focus now.
	///
	/// It must be a text field or combo box that is not the field that had
	/// focus before the shortcut, not the Save As name field and not the
	/// search field, and it must either hold a path already or sit in a
	/// sheet, popover or dialog: then a path can never land in the file name.
	/// - Parameter original: The element that had focus before Cmd+Shift+G.
	/// - Returns: The field, or nil if Go to Folder is not open and focused.
	private static func goToFolderField(original: AXUIElement?) -> AXUIElement? {
		guard let field = focusedElement() else { return nil }
		let role = string(field, kAXRoleAttribute)
		guard role == "AXTextField" || role == "AXComboBox" else { return nil }
		if let original = original, CFEqual(field, original) { return nil }
		if string(field, kAXIdentifierAttribute) == "saveAsNameTextField" { return nil }
		if string(field, kAXSubroleAttribute) == "AXSearchField" { return nil }
		// A remote panel may not expose the sheet around the field, but the
		// Go to Folder field always holds a path (the last one, or the "/"
		// just typed), which a file name never starts with.
		if let value = string(field, kAXValueAttribute), value.hasPrefix("/") || value.hasPrefix("~") {
			return field
		}
		// The field's container: Go to Folder is its own sheet or popover.
		var element: AXUIElement? = field
		for _ in 0..<12 {
			guard let current = element, let parent = attributeElement(current, kAXParentAttribute) else { break }
			let parentRole = string(parent, kAXRoleAttribute)
			if parentRole == "AXSheet" || parentRole == "AXPopover" || string(parent, kAXSubroleAttribute) == "AXDialog" {
				return field
			}
			element = parent
		}
		return nil
	}

	/// Puts the path into the Go to Folder field: sets AXValue, and types the
	/// path if the field did not take it (some remote panels refuse writes).
	/// - Parameters:
	///   - path: The folder path.
	///   - field: The verified Go to Folder field.
	private func enterPath(_ path: String, into field: AXUIElement) {
		if AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, path as CFString) == .success,
			Self.string(field, kAXValueAttribute) == path {
			log("folderSnap: path set in the Go to Folder field")
			return
		}
		log("folderSnap: typing the path into the Go to Folder field")
		postKey(CGKeyCode(kVK_ANSI_A), flags: .maskCommand)
		typeText(path)
	}

	/// Posts one key press with exactly the given modifiers.
	/// - Parameters:
	///   - key: The virtual key code.
	///   - flags: The modifiers; assigned, not added, so held keys do not leak in.
	private func postKey(_ key: CGKeyCode, flags: CGEventFlags) {
		if WakeGuard.suppresses("a dialog keystroke") { return }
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
		if WakeGuard.suppresses("dialog typing") { return }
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
			log("folderSnap: HUD shown")
		}
	}

	/// Hides the HUD and lets the daemon go back to having no windows at all.
	func hide() {
		guard let panel = panel, panel.isVisible else { return }
		panel.orderOut(nil)
		log("folderSnap: HUD hidden")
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
