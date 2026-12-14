// Role: Entry point of EmigreDaemon, the headless LaunchAgent. Parses command line
//	options, loads config.json, starts the event tap, the config watcher and the
//	XPC listeners, then runs the main run loop.

import EmigreShared
import AppKit
import ApplicationServices

let usageText = """
Usage: EmigreDaemon [option]
	(no option)	Run in the foreground (Ctrl+C stops it)
	--verbose	Run and log decisions
	--init-config	Create the config file if missing, then exit
	--check-config	Validate the config file and print effective values
	--help		Show this help
"""

let arguments = Array(CommandLine.arguments.dropFirst())
let validOptions = ["--verbose", "--init-config", "--check-config", "--help"]
if arguments.count > 1 || arguments.contains(where: { !validOptions.contains($0) }) {
	fputs(usageText + "\n", stderr)
	exit(2)
}
let option = arguments.first

// Root would use the wrong home directory and leave root-owned files behind.
if geteuid() == 0 {
	log("do not run as root or with sudo")
	exit(1)
}

switch option {
case "--help":
	print(usageText)
	exit(0)
case "--init-config":
	exit(createConfigIfMissing() ? 0 : 1)
case "--check-config":
	do {
		let result = try loadConfigFile()
		result.warnings.forEach { log("warning: config: \($0)") }
		print("EmigreDaemon \(emigreVersion)")
		print("valid: \(configPath)")
		print(result.config.summary)
		exit(0)
	} catch {
		log("invalid config \(configPath): \((error as? ConfigError)?.reason ?? error.localizedDescription)")
		exit(1)
	}
default:
	break
}
verbose = option == "--verbose"

// Register new handlers here.
let finderActions = FinderActions()
let hotkeyHandler = HotkeyHandler(finder: finderActions)
// FolderSnap receives its config through router.apply like the other handlers.
let folderSnap = FolderSnapController()
let router = EventRouter(handlers: [hotkeyHandler, ZoomHandler(), folderSnap])
let displayWatcher = DisplayWatcher()
let startedAt = Date()

// Load before the permission check so the file exists even on a failed first run.
createConfigIfMissing()
let watcher = ConfigWatcher {
	router.apply($0)
	finderActions.apply($0.finder)
	displayWatcher.apply($0.displays)
}
watcher.start()

// SIGTERM and Ctrl+C exit with status 0, so launchd does not treat them as a crash.
let signalSources: [DispatchSourceSignal] = [SIGTERM, SIGINT].map { number in
	signal(number, SIG_IGN)
	let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
	source.setEventHandler { exit(0) }
	source.resume()
	return source
}

// A real AppKit run loop keeps NSWorkspace.frontmostApplication current.
let application = NSApplication.shared
application.setActivationPolicy(.prohibited)

// Only an interactive run may show permission prompts; launchd runs have no TTY.
let interactive = isatty(STDIN_FILENO) != 0
if interactive {
	// A suspended process holding an active tap would stall input.
	signal(SIGTSTP, SIG_IGN)
}
let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
let trusted = AXIsProcessTrustedWithOptions([promptKey: interactive] as CFDictionary)
if !CGPreflightListenEventAccess() {
	// Also adds EmigreDaemon to the Input Monitoring list.
	log("Input Monitoring \(CGRequestListenEventAccess() ? "granted" : "not granted yet")")
}

// Only the LaunchAgent owns the Mach service. It listens before the permission
// checks, so a Finder request is answered even while permissions are missing.
let bridge = interactive ? nil : FinderBridgeListener(actions: finderActions)
bridge?.start()

/// Builds the status Emigre.app shows. Only the daemon can tell whether its own
/// binary holds the Device Control and Data Access and Input Monitoring grants,
/// because macOS keys them to the signed binary.
/// - Returns: A snapshot of the daemon, its permissions, the tap and the config.
func currentStatus() -> DaemonStatus {
	DaemonStatus(version: emigreVersion, pid: getpid(), startedAt: startedAt,
		accessibility: AXIsProcessTrusted(), inputMonitoring: CGPreflightListenEventAccess(),
		tap: router.tapState, lastTapRecovery: router.lastRecovery,
		lastTapRecoveryReason: router.lastRecoveryReason, configCheckedAt: watcher.checkedAt,
		configLoadedAt: watcher.loadedAt, configError: watcher.lastError,
		configWarnings: watcher.warnings, hotkeysSuspended: hotkeyHandler.isSuspended)
}
let control = interactive ? nil : ControlListener(status: currentStatus, hotkeys: hotkeyHandler)
control?.start()
let wakeMonitor = WakeMonitor(
	sleeping: {
		WakeGuard.sleeping()
		router.resetHandlers()
	},
	waking: {
		WakeGuard.woke()
		router.resetHandlers()
	},
	check: { router.verifyTap($0) })

// Needs no permission, so it runs even while the event tap cannot.
displayWatcher.start()

// A failure exit lets KeepAlive retry with a fresh process after ThrottleInterval.
var retryTimer: DispatchSourceTimer?
var problem: String?
if !trusted {
	problem = "Device Control and Data Access permission is missing (System Settings > Privacy & Security)"
} else if !router.start() {
	problem = "cannot create the event tap; enable Device Control and Data Access and Input Monitoring"
}
if let problem = problem {
	if interactive {
		log("\(problem); exiting")
		exit(1)
	}
	log("\(problem); serving Finder requests only")
	// Without Device Control and Data Access, wait for the grant. Otherwise retry later.
	let timer = DispatchSource.makeTimerSource(queue: .main)
	timer.schedule(deadline: .now() + (trusted ? 30 : 5), repeating: 5)
	timer.setEventHandler {
		if trusted || AXIsProcessTrusted() {
			log("restarting to retry the event tap")
			exit(1)
		}
	}
	timer.resume()
	retryTimer = timer
} else {
	wakeMonitor.start()
	log(interactive ? "running \(emigreVersion); press Ctrl+C to stop" : "running \(emigreVersion)")
}
application.run()
