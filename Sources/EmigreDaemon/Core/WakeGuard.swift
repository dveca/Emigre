// Role: The daemon's one post-wake guard: filters key events after a sleep and
//	is asked before a synthetic key is posted.

import CoreGraphics
import EmigreShared
import Foundation

/// Touched on the main thread only, like the event tap and the handlers.
enum WakeGuard {
	/// Marks the key-up posted here, so it is not taken for a real release.
	private static let marker: Int64 = 0x454D_4947
	private static var state = WakeSettling()
	private static var logged = false

	private static var now: UInt64 { DispatchTime.now().uptimeNanoseconds }

	static func sleeping() {
		state.sleeping(at: now)
		logged = false
	}

	static func woke() {
		state.woke(at: now)
	}

	/// Sees every key-down and key-up from the tap.
	/// - Parameters:
	///   - type: `.keyDown` or `.keyUp`.
	///   - event: The key event.
	/// - Returns: `true` to swallow it.
	static func filter(type: CGEventType, event: CGEvent) -> Bool {
		let key = event.getIntegerValueField(.keyboardEventKeycode)
		if type == .keyUp {
			if event.getIntegerValueField(.eventSourceUserData) != marker {
				state.keyUp(key, at: now)
			}
			return false
		}
		let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
		switch state.keyDown(key, isRepeat: isRepeat, at: now) {
		case .pass:
			return false
		case .drop:
			return true
		case .dropAndRelease:
			log("wake guard: suppressed a stuck repeat of key \(key)")
			// Outside the tap callback, so input is not held up.
			DispatchQueue.main.async { release(CGKeyCode(truncatingIfNeeded: key)) }
			return true
		}
	}

	/// Posts a key-up, so apps and the window server see the key as released.
	private static func release(_ key: CGKeyCode) {
		guard let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return }
		up.setIntegerValueField(.eventSourceUserData, value: marker)
		up.post(tap: .cgSessionEventTap)
	}

	/// - Parameter what: What would be suppressed, for the log.
	/// - Returns: `true` if it must not be posted now. Logs once per sleep.
	static func suppresses(_ what: String) -> Bool {
		guard state.isOpen(at: now) else { return false }
		if !logged {
			logged = true
			log("wake guard: suppressed \(what)")
		}
		return true
	}
}
