// Role: The protocol every event-tap handler (zoom, hotkeys) implements.

import CoreGraphics
import EmigreShared

/// One input utility driven by the event tap. To add another:
/// 1. Implement this protocol in Handlers/.
/// 2. Add its config section to EmigreShared/AppConfig.swift.
/// 3. Register it in main.swift.
///
/// All calls happen on the main thread.
protocol EventHandler: AnyObject {
	/// Event types this handler wants. The tap listens to the union of all.
	var eventTypes: [CGEventType] { get }
	/// Takes a new configuration.
	/// - Parameter config: The validated configuration just loaded.
	func apply(_ config: AppConfig)
	/// Inspects one event. Must return quickly or macOS disables the tap.
	/// - Parameters:
	///   - type: The event type.
	///   - event: The event.
	/// - Returns: `true` to swallow the event.
	func handle(type: CGEventType, event: CGEvent) -> Bool
	/// Discards transient state (called when the tap was interrupted).
	func reset()
}

extension EventHandler {
	/// Default: a handler with no transient state has nothing to discard.
	func reset() {}
}
