import DVDaemonShared
import AppKit
import CoreGraphics

// Global shortcuts. The matching keyDown is swallowed.
final class HotkeyHandler: EventHandler {
	let eventTypes: [CGEventType] = [.keyDown]
	private var config = HotkeyConfig()
	private let finder: FinderActions
	// Set while DVDaemon.app records a shortcut, so the keys reach the app.
	private var suspendedUntil: DispatchTime?

	init(finder: FinderActions) {
		self.finder = finder
	}

	func apply(_ appConfig: AppConfig) {
		config = appConfig.hotkeys
	}

	var isSuspended: Bool {
		guard let until = suspendedUntil else { return false }
		if DispatchTime.now() < until { return true }
		suspendedUntil = nil
		return false
	}

	// 0 resumes at once. Never longer than maxHotkeySuspendSeconds.
	func suspend(seconds: Int) {
		let clamped = min(max(seconds, 0), maxHotkeySuspendSeconds)
		suspendedUntil = clamped == 0 ? nil : .now() + .seconds(clamped)
		log(clamped == 0 ? "hotkeys resumed" : "hotkeys suspended for \(clamped) s (recording a shortcut)")
	}

	func handle(type: CGEventType, event: CGEvent) -> Bool {
		if isSuspended || !config.enabled {
			return false
		}
		let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
		// Modifiers must match exactly; Caps Lock and Fn are ignored.
		let flags = event.flags.intersection(allModifiers)
		let matches = { (key: Hotkey) in key.enabled && key.keyCode == keyCode && key.modifiers == flags }
		let name: String
		let run: () -> Void
		if let action = config.bindings.first(where: { matches($0.value) })?.key {
			name = action.rawValue
			run = { self.perform(action) }
		} else if let entry = config.custom.first(where: { matches($0.key) }) {
			name = entry.name
			run = { self.runCommand(entry) }
		} else {
			return false
		}
		// Holding the keys repeats: swallow, but act only once.
		if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
			if verbose {
				log("hotkey: \(name)")
			}
			// Run outside the tap callback so input is never stalled.
			DispatchQueue.main.async(execute: run)
		}
		return true
	}

	// Does not wait for the command, so neither input nor reloads are blocked.
	private func runCommand(_ entry: CustomHotkey) {
		DispatchQueue.global(qos: .userInitiated).async {
			let process = Process()
			process.executableURL = URL(fileURLWithPath: "/bin/zsh")
			process.arguments = ["-c", entry.command]
			process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
			process.standardInput = FileHandle.nullDevice
			process.terminationHandler = { finished in
				if finished.terminationStatus != 0 {
					log("warning: hotkey \"\(entry.name)\" exited with status \(finished.terminationStatus)")
				}
			}
			do {
				try process.run()
			} catch {
				log("warning: hotkey \"\(entry.name)\" could not run: \(error.localizedDescription)")
			}
		}
	}

	private func perform(_ action: HotkeyAction) {
		switch action {
		case .openSystemSettings:
			openSystemSettings()
		case .quitAllApps:
			quitAllApps()
		case .newTextFile:
			finder.newTextFileHere()
		case .openTerminalHere:
			finder.openTerminalHere()
		case .copyFolderPath:
			finder.copyFolderPath()
		case .toggleHiddenFiles:
			finder.toggleHiddenFiles()
		}
	}

	// Launches the app, or brings it forward if already running.
	private func openSystemSettings() {
		let id = "com.apple.systempreferences"
		guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
			log("warning: System Settings not found")
			return
		}
		let options = NSWorkspace.OpenConfiguration()
		options.activates = true
		NSWorkspace.shared.openApplication(at: url, configuration: options) { _, error in
			if let error = error {
				log("warning: cannot open System Settings: \(error.localizedDescription)")
			}
		}
	}

	// terminate() is a polite quit, so apps with unsaved work still prompt.
	private func quitAllApps() {
		for app in NSWorkspace.shared.runningApplications
		where app.activationPolicy == .regular
			&& app.bundleIdentifier != "com.apple.finder"
			&& app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
			if !app.terminate() {
				log("warning: could not ask \(app.bundleIdentifier ?? "unknown app") to quit")
			}
		}
	}
}
