// Role: Manages the LaunchAgent through launchctl: state, start, stop, restart.

import AppKit
import EmigreShared

enum DaemonState: Equatable {
	case unknown
	// The binary or the LaunchAgent plist is missing and could not be set up
	// (Emigre.app is not in /Applications, or install.sh was never run).
	case notInstalled
	case running(pid: Int)
	// Loaded in launchd but not running at this moment (launchd starts it on demand).
	case loaded
	// Not loaded, and no "disabled" override: for example after a failed start.
	case stopped
	// Turned off with launchctl disable; stays off across restarts.
	case disabled

	/// true while the agent is loaded in launchd.
	var isOn: Bool {
		switch self {
		case .running, .loaded: return true
		default: return false
		}
	}

	/// A short label for the state.
	var title: String {
		switch self {
		case .unknown: return "Checking..."
		case .notInstalled: return "Not installed"
		case .running: return "Running"
		case .loaded: return "On (idle)"
		case .stopped: return "Stopped"
		case .disabled: return "Off"
		}
	}

	/// A few words for the one-line header; `detail` is the full sentence.
	var summary: String {
		switch self {
		case .unknown: return "Asking launchd"
		case .notInstalled: return "Move Emigre.app to Applications"
		case .running(let pid): return "Background service, pid \(pid)"
		case .loaded: return "Starts on demand"
		case .stopped: return "Installed, not loaded"
		case .disabled: return "Zoom and hotkeys are inactive"
		}
	}

	/// A sentence that tells the user what the state means and what to do.
	var detail: String {
		switch self {
		case .unknown: return "Asking launchd about \(daemonLabel)."
		case .notInstalled: return "Move Emigre.app to /Applications and open it again; it then sets up EmigreDaemon by itself."
		case .running(let pid): return "EmigreDaemon is running (pid \(pid)). Closing this window does not stop it."
		case .loaded: return "Loaded in launchd; it starts on demand."
		case .stopped: return "Installed but not loaded. Turn it on to start it."
		case .disabled: return "Turned off. Zoom, hotkeys and Finder menu actions are inactive until you turn it on."
		}
	}
}

/// Reads and changes the LaunchAgent with launchctl, always off the main thread.
/// Turning it off uses launchctl disable + bootout so it stays off across
/// restarts; turning it on enables and bootstraps it again.
@MainActor
final class DaemonController: ObservableObject {
	@Published private(set) var state: DaemonState = .unknown
	// What is being done right now, or nil.
	@Published private(set) var busy: String?
	@Published private(set) var lastResult: String?
	@Published private(set) var lastFailed = false
	// Clears a success message a few seconds after it appears.
	private var dismissTask: Task<Void, Never>?
	// Called after every action, so the health checks refresh too.
	var onChange: (() -> Void)?

	let domain = "gui/\(getuid())"
	/// The launchd service target, such as gui/501/com.donveca.Emigre.
	var service: String {
		"\(domain)/\(daemonLabel)"
	}
	let plistPath = realHomeDirectory() + "/Library/LaunchAgents/\(daemonLabel).plist"

	/// Re-reads the LaunchAgent state and publishes it.
	func refresh() async {
		// On a Mac where only Emigre.app was dragged to /Applications there is no
		// agent yet: write it, then start it like the On switch does.
		if !uninstalled, installEmbeddedAgentIfNeeded() {
			// Registers the extension inside this app bundle so Finder can load
			// it; turnOn then enables it. Neither needs administrator rights.
			_ = await ProcessRunner.run(ProcessRunner.pluginkit, ["-a", installedExtensionPath])
			await turnOn()
			return
		}
		state = await detect()
	}

	// Set after Uninstall so the agent is not written again while the app is
	// being moved to the Trash.
	private var uninstalled = false

	/// Writes ~/Library/LaunchAgents/com.donveca.Emigre.plist pointing at the
	/// daemon inside Emigre.app, with no sudo (refresh registers the extension).
	///
	/// Does nothing when an agent already runs a binary that exists, which keeps
	/// the ./install.sh setup (/usr/local/bin) untouched.
	/// - Returns: `true` if a plist was written and the agent still has to be started.
	private func installEmbeddedAgentIfNeeded() -> Bool {
		let files = FileManager.default
		guard files.isExecutableFile(atPath: embeddedDaemonPath) else { return false }
		if let current = launchAgentProgramPath(plistPath: plistPath), files.isExecutableFile(atPath: current) {
			return false
		}
		// The plist is missing, unreadable, or points at a binary that is gone.
		let program = activeDaemonPath()
		guard let text = launchAgentPlistText(programPath: program) else { return false }
		do {
			try files.createDirectory(atPath: (plistPath as NSString).deletingLastPathComponent,
				withIntermediateDirectories: true)
			try text.write(toFile: plistPath, atomically: true, encoding: .utf8)
		} catch {
			lastResult = "Could not write \(plistPath): \(error.localizedDescription)"
			lastFailed = true
			return false
		}
		return true
	}

	/// Works out the LaunchAgent state from files and launchctl.
	///
	/// - Returns: Whether the agent is missing, disabled, loaded or running (with its pid).
	private func detect() async -> DaemonState {
		let files = FileManager.default
		guard files.isExecutableFile(atPath: activeDaemonPath()), files.fileExists(atPath: plistPath) else {
			return .notInstalled
		}
		let printed = await ProcessRunner.run(ProcessRunner.launchctl, ["print", service])
		if printed.ok {
			for line in printed.output.split(separator: "\n") {
				let trimmed = line.trimmingCharacters(in: .whitespaces)
				if trimmed.hasPrefix("pid = "), let pid = Int(trimmed.dropFirst(6)) {
					return .running(pid: pid)
				}
			}
			return .loaded
		}
		let overrides = await ProcessRunner.run(ProcessRunner.launchctl, ["print-disabled", domain])
		for line in overrides.output.split(separator: "\n") where line.contains("\"\(daemonLabel)\"") {
			// "disabled" on current macOS, "true" on older releases.
			if line.contains("=> disabled") || line.contains("=> true") {
				return .disabled
			}
		}
		return .stopped
	}

	/// Runs one lifecycle action. Only one runs at a time, and the state is
	/// re-read afterwards so the UI never shows a stale value.
	/// - Parameters:
	///   - label: Shown while the action is running.
	///   - work: Does the action and returns whether it worked and a message.
	private func perform(_ label: String, _ work: () async -> (ok: Bool, message: String)) async {
		guard busy == nil else { return }
		busy = label
		dismissTask?.cancel()
		lastResult = nil
		let result = await work()
		busy = nil
		lastResult = result.message
		lastFailed = !result.ok
		await refresh()
		onChange?()
		// Failures stay until the next action, so they can be read.
		if result.ok {
			dismissTask = Task {
				try? await Task.sleep(nanoseconds: 4_000_000_000)
				if !Task.isCancelled {
					lastResult = nil
				}
			}
		}
	}

	/// Waits without blocking the main thread.
	///
	/// - Parameter seconds: How long to wait without blocking the main thread.
	private func sleep(_ seconds: Double) async {
		try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
	}

	/// Asks launchd whether the service is loaded.
	///
	/// - Returns: true if launchctl knows the service (loaded, running or not).
	private func isLoaded() async -> Bool {
		await ProcessRunner.run(ProcessRunner.launchctl, ["print", service]).ok
	}

	/// Enables and bootstraps the agent and the Finder extension.
	func turnOn() async {
		await perform("Turning Emigre on...") {
			guard FileManager.default.fileExists(atPath: plistPath) else {
				return (false, "The LaunchAgent plist is missing. Move Emigre.app to /Applications and open it again.")
			}
			let enabled = await ProcessRunner.run(ProcessRunner.launchctl, ["enable", service])
			if !enabled.ok {
				return (false, "launchctl enable failed: \(enabled.text)")
			}
			var started = await isLoaded()
			var failure = ""
			for _ in 0..<5 where !started {
				let result = await ProcessRunner.run(ProcessRunner.launchctl, ["bootstrap", domain, plistPath])
				started = result.ok
				if !result.ok {
					failure = result.text
					// bootstrap fails when the service is already loaded.
					started = await isLoaded()
					if !started {
						await sleep(1)
					}
				}
			}
			guard started else {
				return (false, "launchctl bootstrap failed: \(failure)")
			}
			let finder = await ProcessRunner.run(ProcessRunner.pluginkit, ["-e", "use", "-i", finderExtensionID])
			if !finder.ok {
				return (false, "Emigre is on, but the Finder extension could not be enabled: \(finder.text)")
			}
			return (true, "Emigre is on.")
		}
	}

	/// Disables and boots out the agent and the Finder extension; nothing is uninstalled.
	func turnOff() async {
		await perform("Turning Emigre off...") {
			let disabled = await ProcessRunner.run(ProcessRunner.launchctl, ["disable", service])
			if !disabled.ok {
				return (false, "launchctl disable failed: \(disabled.text)")
			}
			_ = await ProcessRunner.run(ProcessRunner.launchctl, ["bootout", service])
			// bootout can finish asynchronously.
			for _ in 0..<20 {
				if !(await isLoaded()) { break }
				await sleep(0.5)
			}
			if await isLoaded() {
				return (false, "EmigreDaemon did not stop within 10 seconds.")
			}
			// Without the daemon the menu items could not do anything.
			_ = await ProcessRunner.run(ProcessRunner.pluginkit, ["-e", "ignore", "-i", finderExtensionID])
			return (true, "Emigre is off and stays off after a restart until you turn it on.")
		}
	}

	/// Restarts the agent with launchctl kickstart -k, for example after the user
	/// grants Input Monitoring (macOS applies it only to a new process).
	func restart() async {
		await perform("Restarting EmigreDaemon...") {
			guard await isLoaded() else {
				return (false, "Emigre is off. Turn it on instead.")
			}
			let result = await ProcessRunner.run(ProcessRunner.launchctl, ["kickstart", "-k", service])
			return result.ok ? (true, "EmigreDaemon restarted.") : (false, "launchctl kickstart failed: \(result.text)")
		}
	}

	/// Removes everything Emigre installed: unloads and deletes the LaunchAgent,
/// unregisters the Finder extension, trashes the config folder, removes any
/// legacy /usr/local/bin daemon (one admin prompt) and trashes the app.
	/// - Returns: One report line per step.
	func uninstall() async -> [String] {
		var report: [String] = []
		uninstalled = true
		await perform("Uninstalling Emigre...") {
			let files = FileManager.default
			_ = await ProcessRunner.run(ProcessRunner.launchctl, ["bootout", service])
			for _ in 0..<20 {
				if !(await isLoaded()) { break }
				await sleep(0.5)
			}
			report.append(await isLoaded() ? "FAILED: EmigreDaemon is still loaded" : "Stopped EmigreDaemon")
			// Clears a "disabled" override, so a later install starts normally.
			_ = await ProcessRunner.run(ProcessRunner.launchctl, ["enable", service])
			report.append("Cleared the launchctl disable override")
			do {
				if files.fileExists(atPath: plistPath) {
					try files.removeItem(atPath: plistPath)
				}
				report.append("Removed \(plistPath)")
			} catch {
				report.append("FAILED: remove \(plistPath): \(error.localizedDescription)")
			}
			_ = await ProcessRunner.run(ProcessRunner.pluginkit, ["-e", "ignore", "-i", finderExtensionID])
			let removed = await ProcessRunner.run(ProcessRunner.pluginkit, ["-r", installedExtensionPath])
			report.append(removed.ok ? "Unregistered the Finder extension"
				: "FAILED: pluginkit -r: \(removed.text)")
			report.append(trash(configDirectory, "the config folder"))
			if let line = await removeLegacyBinaries() {
				report.append(line)
			}
			// The running bundle, and /Applications/Emigre.app if that is a different
			// copy, so no copy is left behind that would set the agent up again.
			var bundles = [Bundle.main.bundlePath]
			if !bundles.contains(installedAppPath) {
				bundles.append(installedAppPath)
			}
			for bundle in bundles {
				report.append(trash(bundle, "Emigre.app"))
			}
			let failed = report.contains { $0.hasPrefix("FAILED") || $0.hasPrefix("SKIPPED") }
			return (!failed, failed ? "Uninstall finished with problems." : "Emigre was uninstalled.")
		}
		return report
	}

	/// Removes the daemon copies that ./install.sh (or an older release) put in
	/// /usr/local/bin. That folder is root-owned, so one native administrator
	/// prompt (password or Touch ID) is shown by macOS; the app never sees the
	/// password and no Terminal is needed.
	/// - Returns: One report line, or nil if neither binary exists.
	private func removeLegacyBinaries() async -> String? {
		let paths = [daemonBinaryPath, Self.oldDaemonBinaryPath]
		let present = paths.filter { FileManager.default.fileExists(atPath: $0) }
		guard !present.isEmpty else { return nil }
		// -f so a binary that is already gone is not an error.
		let script = "do shell script \"rm -f \(paths.joined(separator: " "))\" with administrator privileges "
			+ "with prompt \"Emigre needs an administrator to remove \(present.joined(separator: " and ")).\""
		// Long timeout: the user may take a while to authenticate.
		let result = await ProcessRunner.run("/usr/bin/osascript", ["-e", script], timeout: 300)
		return result.ok ? "Removed \(present.joined(separator: ", "))"
			: "SKIPPED: \(present.joined(separator: ", ")) was not removed (\(result.text)). Remove it with: sudo rm \(paths.joined(separator: " "))"
	}

	/// The daemon binary name before the rename to EmigreDaemon.
	private static let oldDaemonBinaryPath = "/usr/local/bin/emigred"

	/// Moves an item to the Trash instead of deleting it.
	/// - Parameters:
	///   - path: What to move.
	///   - name: How to call it in the report.
	/// - Returns: One report line.
	private func trash(_ path: String, _ name: String) -> String {
		guard FileManager.default.fileExists(atPath: path) else { return "Nothing to remove for \(name)" }
		do {
			try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
			return "Moved \(name) to the Trash (\(path))"
		} catch {
			return "FAILED: move \(name) to the Trash: \(error.localizedDescription)"
		}
	}
}
