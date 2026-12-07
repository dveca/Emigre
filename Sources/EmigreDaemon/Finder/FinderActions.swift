// Role: The Finder actions the daemon performs on behalf of the Finder extension and
//	the hotkeys: new file, open here, copy path, toggle hidden files, and so on.

import AppKit
import ApplicationServices
import EmigreShared

private let finderBundleID = "com.apple.finder"
private let returnKey: CGKeyCode = 36
private let periodKey: CGKeyCode = 47
private let maxPastedLinks = 100

// Performs the Finder menu and hotkey actions. Entry points run on the main
// thread. File work runs on a queue of its own: a privacy prompt can block it,
// and blocking the main thread would stall the event tap.
final class FinderActions {
	private var config = FinderConfig()
	private let work = DispatchQueue(label: "com.donveca.Emigre.finder", qos: .userInitiated)
	private var panelOpen = false

	func apply(_ config: FinderConfig) {
		self.config = config
	}

	// A request from the menu. Menu switches in the config are enforced here too.
	func handle(_ request: FinderRequest, completion: @escaping (FinderReply) -> Void) {
		guard isAllowed(request) else {
			finish(FinderReply(ok: false, message: "action is disabled or incomplete"), completion)
			return
		}
		run(request, config: config, completion: completion)
	}

	private func isAllowed(_ request: FinderRequest) -> Bool {
		guard config.enabled else { return false }
		switch request.action {
		case .newFile:
			return config.newFileEnabled && request.type.map(config.newFileTypes.contains) == true
		case .newFromTemplate:
			return config.newFileEnabled && request.template != nil
		case .openHere:
			// Only entries that are in the config can be launched.
			let entry = request.custom.map(OpenEntry.custom) ?? request.app.map(OpenEntry.builtin)
			return config.openHereEnabled && entry.map(config.openApps.contains) == true
		case .pasteAsFile:
			return config.pasteAsFile
		case .pasteSymlink, .pasteAlias:
			return config.pasteLinks
		case .newSymlink, .newAlias:
			return config.newLink
		case .toggleHiddenFiles:
			return config.toggleHiddenFiles
		}
	}

	private func run(_ request: FinderRequest, config: FinderConfig,
		completion: @escaping (FinderReply) -> Void) {
		work.async {
			do {
				let folder = try validatedFolder(request.folder)
				switch request.action {
				case .newFile:
					guard let type = request.type else { throw FileError("missing file type") }
					let url = try createNewFile(type, in: folder, executableScripts: config.executableScripts)
					self.created([url], rename: config.renameAfterCreate, completion)
				case .newFromTemplate:
					let url = try createFromTemplate(request.template ?? "", in: folder)
					self.created([url], rename: config.renameAfterCreate, completion)
				case .openHere:
					if let custom = request.custom {
						self.open(folder, at: custom.applicationURL(), name: custom.app, completion)
					} else {
						guard let app = request.app else { throw FileError("missing app") }
						let id = app.bundleID(terminal: config.terminalBundleID)
						self.open(folder, at: NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), name: id,
							completion)
					}
				case .pasteAsFile:
					self.created([try self.saveClipboard(in: folder)], rename: false, completion)
				case .pasteSymlink, .pasteAlias:
					let targets = self.clipboardFiles()
					guard !targets.isEmpty else { throw FileError("no files on the clipboard") }
					let alias = request.action == .pasteAlias
					let urls = try targets.prefix(maxPastedLinks).map {
						alias ? try createAlias(to: $0, in: folder) : try createSymlink(to: $0, in: folder)
					}
					self.created(urls, rename: false, completion)
				case .newSymlink, .newAlias:
					self.chooseTarget(for: folder, alias: request.action == .newAlias, completion)
				case .toggleHiddenFiles:
					DispatchQueue.main.async {
						self.report(completion) {
							try self.postToFinder(periodKey, [.maskCommand, .maskShift])
							return "toggled hidden files"
						}
					}
				}
			} catch {
				DispatchQueue.main.async {
					self.finish(FinderReply(ok: false, message: "\(error)"), completion)
				}
			}
		}
	}

	// Main thread. Failures beep and are logged.
	private func finish(_ reply: FinderReply, _ completion: (FinderReply) -> Void) {
		if !reply.ok {
			log("warning: finder: \(reply.message)")
			NSSound.beep()
		} else if verbose {
			log("finder: \(reply.message)")
		}
		completion(reply)
	}

	private func report(_ completion: (FinderReply) -> Void, _ body: () throws -> String) {
		do {
			finish(FinderReply(ok: true, message: try body()), completion)
		} catch {
			finish(FinderReply(ok: false, message: "\(error)"), completion)
		}
	}

	// Selects the new items and optionally starts renaming a single one.
	private func created(_ urls: [URL], rename: Bool, _ completion: @escaping (FinderReply) -> Void) {
		DispatchQueue.main.async {
			NSWorkspace.shared.activateFileViewerSelecting(urls)
			if rename && urls.count == 1 {
				// Give Finder time to show and select the file.
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
					guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == finderBundleID else { return }
					try? self.postToFinder(returnKey, [])
				}
			}
			self.finish(FinderReply(ok: true, message: "created \(urls.map { $0.path }.joined(separator: ", "))"),
				completion)
		}
	}

	private func postToFinder(_ key: CGKeyCode, _ flags: CGEventFlags) throws {
		guard AXIsProcessTrusted() else { throw FileError("Device Control and Data Access permission is missing") }
		guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: finderBundleID).first
		else { throw FileError("Finder is not running") }
		let source = CGEventSource(stateID: .privateState)
		for down in [true, false] {
			let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
			// Explicit flags, so keys the user is still holding are not added.
			event?.flags = flags
			event?.postToPid(finder.processIdentifier)
		}
	}

	private func open(_ folder: String, at url: URL?, name: String, _ completion: @escaping (FinderReply) -> Void) {
		DispatchQueue.main.async {
			guard let app = url else {
				self.finish(FinderReply(ok: false, message: "app not installed: \(name)"), completion)
				return
			}
			let options = NSWorkspace.OpenConfiguration()
			options.activates = true
			NSWorkspace.shared.open([URL(fileURLWithPath: folder, isDirectory: true)], withApplicationAt: app,
				configuration: options) { _, error in
				DispatchQueue.main.async {
					self.finish(FinderReply(ok: error == nil,
						message: error?.localizedDescription ?? "opened \(folder) with \(name)"), completion)
				}
			}
		}
	}

	private func clipboardFiles() -> [URL] {
		let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
		return NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
	}

	// An image wins over text. Copied files are refused: their clipboard also
	// holds an icon image and the name, which is not what "paste" means.
	private func saveClipboard(in folder: String) throws -> URL {
		let pasteboard = NSPasteboard.general
		if #available(macOS 15.4, *), pasteboard.accessBehavior != .alwaysAllow {
			log("note: clipboard access is not \"always allow\"; see Privacy & Security > Paste from Other Apps")
		}
		guard clipboardFiles().isEmpty else { throw FileError("the clipboard holds files") }
		var png = pasteboard.data(forType: .png)
		if png == nil, let tiff = pasteboard.data(forType: .tiff) {
			png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
		}
		if let png = png {
			return try writeNewFile(png, in: folder, base: clipboardBaseName(), ext: "png")
		}
		if let text = pasteboard.string(forType: .string), !text.isEmpty {
			return try writeNewFile(Data(text.utf8), in: folder, base: clipboardBaseName(), ext: "txt")
		}
		throw FileError("no text or image on the clipboard (or access was refused)")
	}

	private func chooseTarget(for folder: String, alias: Bool, _ completion: @escaping (FinderReply) -> Void) {
		// A run loop block, not a main queue block: the modal panel must not
		// hold up other main queue work (hotkeys, config reload).
		RunLoop.main.perform {
			guard !self.panelOpen else {
				self.finish(FinderReply(ok: false, message: "a file picker is already open"), completion)
				return
			}
			self.panelOpen = true
			// Answer now; the extension does not wait for the user.
			completion(FinderReply(ok: true, message: "choosing a target"))
			NSApp.setActivationPolicy(.accessory)
			NSApp.activate(ignoringOtherApps: true)
			let panel = NSOpenPanel()
			panel.canChooseFiles = true
			panel.canChooseDirectories = true
			panel.resolvesAliases = false
			panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true)
			panel.message = alias ? "Choose the original for the new alias" : "Choose the target of the new symlink"
			panel.prompt = alias ? "Make Alias" : "Make Symlink"
			let response = panel.runModal()
			NSApp.setActivationPolicy(.prohibited)
			self.panelOpen = false
			guard response == .OK, let target = panel.url else { return }
			self.work.async {
				do {
					let url = alias ? try createAlias(to: target, in: folder) : try createSymlink(to: target, in: folder)
					self.created([url], rename: false) { _ in }
				} catch {
					DispatchQueue.main.async {
						self.finish(FinderReply(ok: false, message: "\(error)")) { _ in }
					}
				}
			}
		}
		CFRunLoopWakeUp(CFRunLoopGetMain())
	}

	// MARK: Hotkeys. They act on the folder of the front Finder window.

	func newTextFileHere() {
		withActiveFolder { folder in
			self.run(FinderRequest(action: .newFile, folder: folder, type: .txt), config: self.config) { _ in }
		}
	}

	func openTerminalHere() {
		withActiveFolder { folder in
			self.run(FinderRequest(action: .openHere, folder: folder, app: .terminal), config: self.config) { _ in }
		}
	}

	func copyFolderPath() {
		withActiveFolder { folder in
			NSPasteboard.general.clearContents()
			NSPasteboard.general.setString(copyablePath(folder), forType: .string)
		}
	}

	func toggleHiddenFiles() {
		guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == finderBundleID else {
			NSSound.beep()
			return
		}
		report({ _ in }) {
			try postToFinder(periodKey, [.maskCommand, .maskShift])
			return "toggled hidden files"
		}
	}

	private func withActiveFolder(_ body: @escaping (String) -> Void) {
		activeFinderFolder { folder in
			guard let folder = folder else {
				NSSound.beep()
				return
			}
			body(folder)
		}
	}
}
