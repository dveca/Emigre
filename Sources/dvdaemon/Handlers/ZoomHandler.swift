import DVDaemonShared
import AppKit
import CoreGraphics

// Control + scroll wheel -> Cmd + Plus / Cmd + Minus for the frontmost app.
final class ZoomHandler: EventHandler {
	let eventTypes: [CGEventType] = [.scrollWheel]

	// Virtual key codes are physical positions on the US ANSI layout.
	private let keyEqual: CGKeyCode = 24
	private let keyMinus: CGKeyCode = 27
	private var config = ZoomConfig()
	private var accumulator = 0.0
	private var lastScrollNanos: UInt64 = 0
	private var lastEmitNanos: UInt64 = 0

	func apply(_ appConfig: AppConfig) {
		config = appConfig.zoom
		reset()
	}

	// lastEmitNanos is kept so the debounce cannot be bypassed.
	func reset() {
		accumulator = 0
		lastScrollNanos = 0
	}

	private func postZoomKey(_ keyCode: CGKeyCode) {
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

	// true swallows the event; false passes it on.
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

		let now = DispatchTime.now().uptimeNanoseconds
		if now - lastScrollNanos > UInt64(config.idleResetMs) * 1_000_000 {
			accumulator = 0
		}
		lastScrollNanos = now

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

		trace("\(zoomIn ? "zoom in" : "zoom out") x\(count)")
		for _ in 0..<count {
			postZoomKey(zoomIn ? keyEqual : keyMinus)
		}
		lastEmitNanos = now
		accumulator = 0
		return true
	}
}
