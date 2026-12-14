// Role: The state behind the post-wake guard: which key repeats to drop, and
//	whether input is still settling.

/// After a sleep, a key release can be lost while USB devices come back, and
/// macOS then repeats that key for ever. So from sleep on, every repeat is
/// dropped until a fresh key press after the settling window (or the release of
/// the repeating key) shows that the keyboard is reporting again. Holding a key
/// needs such a press first, so normal typing is not affected.
///
/// Times are uptime nanoseconds, which do not advance during sleep.
public struct WakeSettling {
	/// How long input settles after a wake.
	public static let afterWake: UInt64 = 1_500_000_000
	/// Upper limit for the window opened before sleep, in awake time. It covers
	/// keys that arrive before the wake notification.
	public static let beforeSleep: UInt64 = 10_000_000_000

	/// What to do with a key-down.
	public enum Verdict: Equatable {
		case pass
		case drop
		/// Drop it, and post a key-up: it is the first repeat of a stuck key.
		case dropAndRelease
	}

	private var end: UInt64 = 0
	private var guarding = false
	private var stuckKey: Int64?

	/// Creates the state of a Mac that has not slept.
	public init() {}

	/// The Mac or its screens are about to sleep.
	/// - Parameter now: The current uptime.
	public mutating func sleeping(at now: UInt64) {
		end = now + Self.beforeSleep
		guarding = true
		stuckKey = nil
	}

	/// The Mac or its screens woke; replaces the window opened before sleep.
	/// - Parameter now: The current uptime.
	public mutating func woke(at now: UInt64) {
		end = now + Self.afterWake
		guarding = true
	}

	/// - Parameter now: The current uptime.
	/// - Returns: `true` while the settling window is open.
	public func isOpen(at now: UInt64) -> Bool {
		now < end
	}

	/// - Parameters:
	///   - key: The virtual key code.
	///   - isRepeat: Whether this is an autorepeat.
	///   - now: The current uptime.
	/// - Returns: What to do with the event.
	public mutating func keyDown(_ key: Int64, isRepeat: Bool, at now: UInt64) -> Verdict {
		if !isRepeat {
			if stuckKey == key {
				stuckKey = nil
			}
			if !isOpen(at: now) {
				guarding = false
				stuckKey = nil
			}
			return .pass
		}
		guard guarding else { return .pass }
		if stuckKey == key {
			return .drop
		}
		stuckKey = key
		return .dropAndRelease
	}

	/// A real key release (not one posted by the guard itself).
	/// - Parameters:
	///   - key: The virtual key code.
	///   - now: The current uptime.
	public mutating func keyUp(_ key: Int64, at now: UInt64) {
		guard stuckKey == key else { return }
		stuckKey = nil
		if !isOpen(at: now) {
			guarding = false
		}
	}
}
