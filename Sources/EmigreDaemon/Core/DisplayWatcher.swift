// Role: Remembers the connected displays and, when one is missing after a wake,
//	asks macOS to detect displays again and restores the previous arrangement.

import AppKit
import EmigreShared

/// One display as it was last seen while the Mac was awake.
private struct DisplayState {
	let uuid: String
	let origin: CGPoint
	let mode: CGDisplayMode?
	/// The UUID of the display this one mirrors, if any.
	let mirrorOf: String?
}

/// All state is touched on the main queue only.
final class DisplayWatcher {
	private static let retryInterval = 5.0
	private static let retryLimit = 30.0
	/// Changes must hold this long before they are remembered, so displays that
	/// drop while the Mac is going to sleep are not forgotten.
	private static let settleDelay = 3.0

	private var enabled = false
	private var known: [DisplayState] = []
	private var asleep = false
	private var recovering = false
	private var pendingSnapshot: DispatchWorkItem?
	private var pendingRetry: DispatchWorkItem?
	private var observers: [NSObjectProtocol] = []

	/// Applies the displays section of a loaded config.
	/// - Parameter config: The new settings.
	func apply(_ config: DisplaysConfig) {
		enabled = config.redetectAfterWake
		if !enabled {
			pendingRetry?.cancel()
			recovering = false
		}
	}

	/// Takes the first snapshot and starts observing sleep, wake and display changes.
	func start() {
		known = Self.current()
		CGDisplayRegisterReconfigurationCallback({ _, flags, context in
			guard let context = context, !flags.contains(.beginConfigurationFlag) else { return }
			let watcher = Unmanaged<DisplayWatcher>.fromOpaque(context).takeUnretainedValue()
			DispatchQueue.main.async { watcher.scheduleSnapshot() }
		}, Unmanaged.passUnretained(self).toOpaque())

		let center = NSWorkspace.shared.notificationCenter
		for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				self?.slept()
			})
		}
		for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				self?.woke()
			})
		}
	}

	private func slept() {
		asleep = true
		recovering = false
		pendingSnapshot?.cancel()
		pendingRetry?.cancel()
	}

	/// System and screen wake both arrive; only the first starts a recovery.
	private func woke() {
		asleep = false
		guard enabled, !recovering else {
			scheduleSnapshot()
			return
		}
		recovering = true
		pendingSnapshot?.cancel()
		retry(after: Self.retryInterval, elapsed: 0)
	}

	private func retry(after delay: Double, elapsed: Double) {
		let work = DispatchWorkItem { [weak self] in
			self?.check(elapsed: elapsed + delay)
		}
		pendingRetry = work
		DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
	}

	private func check(elapsed: Double) {
		let present = Set(Self.current().map(\.uuid))
		let missing = known.filter { !present.contains($0.uuid) }.count
		if missing == 0 {
			log("displays: all \(known.count) present \(Int(elapsed)) s after wake")
			restore()
		} else if elapsed < Self.retryLimit {
			log("displays: \(missing) missing \(Int(elapsed)) s after wake; \(Self.detect())")
			retry(after: Self.retryInterval, elapsed: elapsed)
			return
		} else {
			log("displays: \(missing) still missing after \(Int(elapsed)) s; giving up")
		}
		// After giving up, the old set is kept until macOS reports a change.
		recovering = false
	}

	private func scheduleSnapshot() {
		guard !asleep, !recovering else { return }
		pendingSnapshot?.cancel()
		let work = DispatchWorkItem { [weak self] in
			guard let self = self, !self.asleep, !self.recovering else { return }
			let displays = Self.current()
			if !displays.isEmpty {
				self.known = displays
			}
		}
		pendingSnapshot = work
		DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay, execute: work)
	}

	/// Puts every remembered display back where it was. Does nothing if the
	/// arrangement is unchanged, to avoid a needless screen flash.
	private func restore() {
		let now = Self.current()
		let unchanged = known.allSatisfy { old in
			now.contains { $0.uuid == old.uuid && $0.origin == old.origin
				&& $0.mode?.ioDisplayModeID == old.mode?.ioDisplayModeID && $0.mirrorOf == old.mirrorOf }
		}
		guard !unchanged else { return }
		let ids = Dictionary(Self.onlineIDs().compactMap { id in Self.uuid(id).map { ($0, id) } },
			uniquingKeysWith: { first, _ in first })
		var transaction: CGDisplayConfigRef?
		guard CGBeginDisplayConfiguration(&transaction) == .success else {
			log("displays: cannot restore the arrangement")
			return
		}
		for state in known {
			guard let id = ids[state.uuid] else { continue }
			if let master = state.mirrorOf.flatMap({ ids[$0] }) {
				CGConfigureDisplayMirrorOfDisplay(transaction, id, master)
				continue
			}
			CGConfigureDisplayMirrorOfDisplay(transaction, id, kCGNullDirectDisplay)
			if let mode = state.mode {
				CGConfigureDisplayWithDisplayMode(transaction, id, mode, nil)
			}
			CGConfigureDisplayOrigin(transaction, id, Int32(state.origin.x), Int32(state.origin.y))
		}
		let result = CGCompleteDisplayConfiguration(transaction, .forSession)
		log(result == .success ? "displays: arrangement restored" : "displays: restore failed (\(result.rawValue))")
	}

	/// The call behind "Detect Displays" in System Settings. It is private, so it
	/// is looked up at run time and may be absent in a future macOS.
	/// - Returns: What happened, for the log.
	private static func detect() -> String {
		typealias Detect = @convention(c) () -> Void
		guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
			let symbol = dlsym(library, "SLSDetectDisplays") else {
			return "display detection is unavailable"
		}
		unsafeBitCast(symbol, to: Detect.self)()
		return "detecting displays"
	}

	private static func onlineIDs() -> [CGDirectDisplayID] {
		var ids = [CGDirectDisplayID](repeating: 0, count: 16)
		var count: UInt32 = 0
		guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
		return Array(ids.prefix(Int(count)))
	}

	private static func uuid(_ id: CGDirectDisplayID) -> String? {
		guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
		return CFUUIDCreateString(nil, uuid) as String
	}

	private static func current() -> [DisplayState] {
		onlineIDs().compactMap { id in
			guard let name = uuid(id) else { return nil }
			let master = CGDisplayMirrorsDisplay(id)
			return DisplayState(uuid: name, origin: CGDisplayBounds(id).origin,
				mode: CGDisplayCopyDisplayMode(id),
				mirrorOf: master == kCGNullDirectDisplay ? nil : uuid(master))
		}
	}
}
