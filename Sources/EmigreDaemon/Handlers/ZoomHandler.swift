// Role: Turns Control + scroll into Command + = / Command + - keystrokes so apps
//	zoom without the user holding Command.

import EmigreShared
import AppKit
import CoreGraphics

/// Control + scroll wheel becomes Cmd + Plus / Cmd + Minus for the frontmost app.
///
/// Notched wheels zoom one step per notch. Continuous devices (trackpads, Magic
/// Mouse) add up point deltas until `pointsPerStep` is reached, so a slow swipe
/// does not fire a burst of zooms.
final class ZoomHandler: EventHandler {
	let eventTypes: [CGEventType] = [.scrollWheel]

	// Virtual key codes are physical positions on the US ANSI layout.
	// Cmd + '=' is the zoom-in shortcut apps share (Cmd + '+' needs Shift).
	private let keyEqual: CGKeyCode = 24
	private let keyMinus: CGKeyCode = 27
	private var config = ZoomConfig()
	private var accumulator = 0.0
	private var lastScrollNanos: UInt64 = 0
	private var lastEmitNanos: UInt64 = 0

	/// Takes the zoom section of a new config and drops any partial scroll.
	/// - Parameter appConfig: The validated configuration just loaded.
	func apply(_ appConfig: AppConfig) {
		config = appConfig.zoom
		reset()
	}

	/// Forgets accumulated scroll. `lastEmitNanos` is kept on purpose so that
	/// resetting (for example on every config reload) cannot bypass the debounce.
	func reset() {
		accumulator = 0
		lastScrollNanos = 0
	}

	/// Posts one key down and key up with only Command held.
	/// - Parameter keyCode: The virtual key code for `=` (zoom in) or `-` (zoom out).
	private func postZoomKey(_ keyCode: CGKeyCode) {
		// A private source keeps the synthetic keys independent of the real
		// keyboard state, which still has Control held.
		let source = CGEventSource(stateID: .privateState)
		// Create both halves first so a key is never left stuck down.
		guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
			let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
			log("warning: could not create keyboard events")
			return
		}
		// Assign (do not insert) the flags: this drops the physically held Control
		// key, so the app sees Cmd + key and not Ctrl + Cmd + key.
		down.flags = .maskCommand
		up.flags = .maskCommand
		down.post(tap: .cgAnnotatedSessionEventTap)
		up.post(tap: .cgAnnotatedSessionEventTap)
	}

	/// Decides whether a scroll event is a zoom gesture and, if so, emits keys.
	/// - Parameters:
	///   - type: The event type; always `.scrollWheel` for this handler.
	///   - event: The scroll event from the tap.
	/// - Returns: `true` to swallow the event, `false` to let it through.
	func handle(type: CGEventType, event: CGEvent) -> Bool {
		if !config.enabled {
			reset()
			return false
		}

		// Require Control without Command or Option. Test individual bits, because
		// flags also carries device-specific bits. Shift, Caps Lock and Fn are ignored.
		let flags = event.flags
		if !flags.contains(.maskControl) || flags.contains(.maskCommand) || flags.contains(.maskAlternate) {
			reset()
			return false
		}

		// Excluded apps (REAPER by default) get the original event untouched.
		let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
		if let id = bundleID, config.excludedBundleIDs.contains(id) {
			if verbose {
				log("pass: excluded app \(id)")
			}
			reset()
			return false
		}

		// From here on every path swallows, so the page never scrolls under Control.

		// Inertial (momentum) events never zoom.
		if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
			return true
		}

		let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
		var line = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
		var point = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)

		// "physical" undoes Natural Scrolling so that wheel forward zooms in.
		var sign = 1.0
		if config.directionMode == "physical",
			NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice == true {
			sign = -sign
		}
		if config.invertDirection {
			sign = -sign
		}
		line *= sign
		point *= sign

		// Idle reset: a pause longer than idleResetMs starts a new gesture, so
		// leftover points from an earlier swipe never cause a surprise zoom.
		let now = DispatchTime.now().uptimeNanoseconds
		if now - lastScrollNanos > UInt64(config.idleResetMs) * 1_000_000 {
			accumulator = 0
		}
		lastScrollNanos = now

		/// Logs the decision for this event when verbose logging is on.
		/// - Parameter action: What was decided, for the log.
		func trace(_ action: String) {
			if verbose {
				log("app=\(bundleID ?? "unknown") continuous=\(continuous) line=\(line)"
					+ " point=\(point) accumulator=\(accumulator) -> \(action)")
			}
		}

		let zoomIn: Bool
		var count = 1
		if !continuous && line != 0 {
			// Notched wheel: one event is one step. Acceleration size is ignored.
			zoomIn = line > 0
			accumulator = 0
			count = config.stepsPerNotch
		} else {
			// Continuous device (or no line delta): add up points to the threshold.
			if point == 0 {
				trace("zero delta, swallowed")
				return true
			}
			if accumulator != 0 && (point > 0) != (accumulator > 0) {
				accumulator = 0
			}
			accumulator += point
			if abs(accumulator) < config.pointsPerStep {
				trace("accumulating")
				return true
			}
			zoomIn = accumulator > 0
		}

		// Debounce: excess input is dropped, never queued.
		if now - lastEmitNanos < UInt64(config.debounceMs) * 1_000_000 {
			trace("debounced")
			accumulator = 0
			return true
		}

		if WakeGuard.suppresses("a zoom keystroke") {
			accumulator = 0
			return true
		}

		trace("\(zoomIn ? "zoom in" : "zoom out") x\(count)")
		for _ in 0..<count {
			postZoomKey(zoomIn ? keyEqual : keyMinus)
		}
		lastEmitNanos = now
		accumulator = 0
		return true
	}
}
