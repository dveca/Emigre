import CoreGraphics
import DVDaemonShared

// One input utility. To add another:
//	1. Implement this protocol in Handlers/.
//	2. Add its config section to DVDaemonShared/AppConfig.swift.
//	3. Register it in main.swift.
// All calls happen on the main thread.
protocol EventHandler: AnyObject {
	// Event types this handler wants. The tap listens to the union of all.
	var eventTypes: [CGEventType] { get }
	func apply(_ config: AppConfig)
	// Return true to swallow the event. Must return quickly.
	func handle(type: CGEventType, event: CGEvent) -> Bool
	// Discard transient state (called when the tap was interrupted).
	func reset()
}

extension EventHandler {
	func reset() {}
}
