import AppKit
import SwiftUI

// DVDaemon.app: the Settings and Control Center. It hosts the Finder extension
// (Contents/PlugIns) but none of the background work, which belongs to the
// dvdaemon LaunchAgent. A regular app while its window is open; closing the
// window quits it, and nothing stays in the Dock or the menu bar.
@main
struct DVDaemonApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
	@StateObject private var model = AppModel()

	var body: some Scene {
		Window("DVDaemon", id: "main") {
			RootView()
				.environmentObject(model)
				.environmentObject(model.config)
				.environmentObject(model.daemon)
				.environmentObject(model.health)
				.environmentObject(model.recorder)
				.frame(minWidth: 860, minHeight: 580)
				.onAppear {
					delegate.model = model
				}
		}
		.windowResizability(.contentMinSize)
		.commands {
			// One window only.
			CommandGroup(replacing: .newItem) {}
		}
	}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
	weak var model: AppModel?

	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
		true
	}

	// Closing the window or quitting with unsaved edits asks first. Cancel
	// reopens the window with the edits intact (they live in AppModel).
	func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
		guard let model = model, model.config.isDirty else { return .terminateNow }
		let alert = NSAlert()
		alert.messageText = "Save changes to config.json?"
		alert.informativeText = "Your changes are not saved yet. If you do not save them, they are lost."
		alert.addButton(withTitle: "Save")
		alert.addButton(withTitle: "Don't Save")
		alert.addButton(withTitle: "Cancel")
		switch alert.runModal() {
		case .alertFirstButtonReturn:
			if model.config.save() != nil {
				return .terminateNow
			}
			model.reopenWindow?()
			return .terminateCancel
		case .alertSecondButtonReturn:
			return .terminateNow
		default:
			model.reopenWindow?()
			return .terminateCancel
		}
	}

	func applicationWillTerminate(_ notification: Notification) {
		model?.recorder.stop()
		model?.control.invalidate()
	}
}
