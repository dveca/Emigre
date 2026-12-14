// Role: Owns the CGEventTap. Receives every key and scroll event, offers it to the
//	handlers in order, and re-enables the tap when macOS disables it.

import ApplicationServices
import CoreGraphics
import EmigreShared
import Foundation

// The router whose tap is live. The invalidation callback is a C function and
// cannot capture context, so it finds the router here.
private weak var activeRouter: EventRouter?

/// Owns the single CGEventTap and passes each event to the interested handlers.
///
/// One tap serves every handler so events are inspected once. The tap is checked
/// again after sleep, on a timer and when macOS invalidates it.
final class EventRouter {
	private let handlers: [EventHandler]
	private var tap: CFMachPort?
	private var source: CFRunLoopSource?
	private var watchdog: DispatchSourceTimer?
	private var started = false
	private(set) var lastRecovery: Date?
	private(set) var lastRecoveryReason: String?

	/// Creates the router.
	///
	/// - Parameter handlers: The handlers, in the order events are offered to them.
	init(handlers: [EventHandler]) {
		self.handlers = handlers
	}

	/// Passes a new configuration to every handler.
	/// - Parameter config: The validated configuration just loaded.
	func apply(_ config: AppConfig) {
		handlers.forEach { $0.apply(config) }
	}

	/// Clears per-gesture state in every handler, for example after the tap was off.
	func resetHandlers() {
		handlers.forEach { $0.reset() }
	}

	/// Whether the tap is running, disabled or missing; reported to Emigre.app.
	var tapState: TapState {
		guard let tap = tap, CFMachPortIsValid(tap) else { return .missing }
		return CGEvent.tapIsEnabled(tap: tap) ? .running : .disabled
	}

	/// Creates the tap and starts the watchdog timer.
	/// - Returns: `false` if macOS refused the tap (permission missing).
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

	/// Creates and enables a session-level tap that can swallow events.
	/// - Returns: `true` on success.
	private func createTap() -> Bool {
		var mask = CGEventMask(0)
		// Key events are needed by the wake guard, whatever the handlers want.
		for type in [.keyDown, .keyUp] + handlers.flatMap({ $0.eventTypes }) {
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

	/// Removes and invalidates the tap and its run loop source.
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

	/// Records and logs a recovery so Diagnostics can show it.
	/// - Parameters:
	///   - what: What was done, such as "re-enabled".
	///   - reason: Why it was needed.
	private func noteRecovery(_ what: String, _ reason: String) {
		lastRecovery = Date()
		lastRecoveryReason = "\(what) (\(reason))"
		log("event tap \(what) (\(reason))")
	}

	/// Re-enables a disabled tap or replaces an invalid one. Without Device Control
	/// and Data Access, or if a new tap cannot be made, exits so launchd (KeepAlive)
	/// starts a fresh process.
	/// - Parameter reason: Who asked, for the log ("watchdog", "wake", ...).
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

	/// Offers one event to the handlers in order.
	/// - Parameters:
	///   - type: The event type.
	///   - event: The event.
	/// - Returns: `nil` to swallow the event, otherwise the event to pass on.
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
		// A key whose release was lost in a sleep or wake must not repeat.
		if (type == .keyDown || type == .keyUp) && WakeGuard.filter(type: type, event: event) {
			return nil
		}
		for handler in handlers where handler.eventTypes.contains(type) {
			if handler.handle(type: type, event: event) {
				return nil
			}
		}
		return pass
	}
}
