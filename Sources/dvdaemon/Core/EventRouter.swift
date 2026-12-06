import ApplicationServices
import CoreGraphics
import DVDaemonShared
import Foundation

// The router whose tap is live. The invalidation callback is a C function and
// cannot capture context, so it finds the router here.
private weak var activeRouter: EventRouter?

// Owns the single event tap and passes each event to the interested handlers.
// The tap is checked again after sleep, on a timer and when macOS invalidates it.
final class EventRouter {
	private let handlers: [EventHandler]
	private var tap: CFMachPort?
	private var source: CFRunLoopSource?
	private var watchdog: DispatchSourceTimer?
	private var started = false
	private(set) var lastRecovery: Date?
	private(set) var lastRecoveryReason: String?

	init(handlers: [EventHandler]) {
		self.handlers = handlers
	}

	func apply(_ config: AppConfig) {
		handlers.forEach { $0.apply(config) }
	}

	func resetHandlers() {
		handlers.forEach { $0.reset() }
	}

	var tapState: TapState {
		guard let tap = tap, CFMachPortIsValid(tap) else { return .missing }
		return CGEvent.tapIsEnabled(tap: tap) ? .running : .disabled
	}

	func start() -> Bool {
		guard createTap() else { return false }
		started = true
		activeRouter = self
		// Cheap: one flag read every 10 s. Catches a tap disabled without an event.
		let timer = DispatchSource.makeTimerSource(queue: .main)
		timer.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(2))
		timer.setEventHandler { [weak self] in self?.verifyTap("watchdog") }
		timer.resume()
		watchdog = timer
		return true
	}

	private func createTap() -> Bool {
		var mask = CGEventMask(0)
		for type in handlers.flatMap({ $0.eventTypes }) {
			mask |= CGEventMask(1) << type.rawValue
		}
		// A C callback cannot capture context, so self travels in userInfo.
		let callback: CGEventTapCallBack = { _, type, event, refcon in
			let router = Unmanaged<EventRouter>.fromOpaque(refcon!).takeUnretainedValue()
			return router.dispatch(type: type, event: event)
		}
		guard let tap = CGEvent.tapCreate(
			tap: .cgSessionEventTap,
			place: .headInsertEventTap,
			options: .defaultTap,
			eventsOfInterest: mask,
			callback: callback,
			userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
			return false
		}
		CFMachPortSetInvalidationCallBack(tap) { _, _ in
			DispatchQueue.main.async { activeRouter?.verifyTap("tap invalidated") }
		}
		let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
		CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
		CGEvent.tapEnable(tap: tap, enable: true)
		self.tap = tap
		self.source = source
		return true
	}

	private func destroyTap() {
		if let source = source {
			CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
		}
		if let tap = tap {
			CGEvent.tapEnable(tap: tap, enable: false)
			CFMachPortInvalidate(tap)
		}
		tap = nil
		source = nil
	}

	private func noteRecovery(_ what: String, _ reason: String) {
		lastRecovery = Date()
		lastRecoveryReason = "\(what) (\(reason))"
		log("event tap \(what) (\(reason))")
	}

	// Re-enables a disabled tap or replaces an invalid one. Without Device Control and Data Access,
	// or if a new tap cannot be made, exits so launchd starts a fresh process.
	func verifyTap(_ reason: String) {
		guard started else { return }
		if !AXIsProcessTrusted() {
			log("Device Control and Data Access permission was revoked; exiting")
			exit(1)
		}
		if let tap = tap, CFMachPortIsValid(tap) {
			if CGEvent.tapIsEnabled(tap: tap) {
				if verbose {
					log("event tap ok (\(reason))")
				}
				return
			}
			resetHandlers()
			CGEvent.tapEnable(tap: tap, enable: true)
			noteRecovery("re-enabled", reason)
			return
		}
		resetHandlers()
		destroyTap()
		guard createTap() else {
			log("cannot recreate the event tap (\(reason)); exiting")
			exit(1)
		}
		noteRecovery("recreated", reason)
	}

	private func dispatch(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
		let pass = Unmanaged.passUnretained(event)
		// macOS disables a slow tap, and the user can too. Re-enable it at once,
		// unless permission was revoked.
		if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
			if !AXIsProcessTrusted() {
				log("Device Control and Data Access permission was revoked; exiting")
				exit(1)
			}
			resetHandlers()
			if let tap = tap {
				CGEvent.tapEnable(tap: tap, enable: true)
			}
			noteRecovery("re-enabled", type == .tapDisabledByTimeout ? "timeout" : "user input")
			return pass
		}
		for handler in handlers where handler.eventTypes.contains(type) {
			if handler.handle(type: type, event: event) {
				return nil
			}
		}
		return pass
	}
}
