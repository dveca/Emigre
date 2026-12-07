// Role: Entry point of Emigre.app, the Control Center. A regular app while its window
//	is open; closing the window leaves the daemon running.

import AppKit
import SwiftUI

// Emigre.app: the Settings and Control Center. It hosts the Finder extension
// (Contents/PlugIns) but none of the background work, which belongs to the
// EmigreDaemon LaunchAgent. A regular app while its window is open; closing the
// window quits it, and nothing stays in the Dock or the menu bar.
@main
struct EmigreApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
	@StateObject private var model = AppModel()

	/// The single window and its menu commands. New Window is removed because the
	/// app has one window only, and Save and Reload are added to the File menu.
	var body: some Scene {
		Window("Emigre", id: "main") {
			RootView()
				.environmentObject(model)
				.environmentObject(model.config)
				.environmentObject(model.daemon)
				.environmentObject(model.health)
				.environmentObject(model.recorder)
				.frame(minWidth: 940, minHeight: 640)
				.onAppear {
					delegate.model = model
				}
		}
		.windowResizability(.contentMinSize)
		.commands {
			// One window only.
			CommandGroup(replacing: .newItem) {}
			CommandGroup(after: .saveItem) {
				FileCommands(model: model, config: model.config)
			}
		}
	}
}

// File > Save (Cmd+S) and File > Reload from Disk (Cmd+R).
private struct FileCommands: View {
	let model: AppModel
	@ObservedObject var config: ConfigDocument

	/// The File menu items, disabled while there is nothing to save.
	var body: some View {
		DVMenuCommand("Save", shortcut: KeyboardShortcut("s", modifiers: .command),
			help: "Writes config.json. Only the settings you changed are touched; unknown keys and the layout of the file are kept.") {
			model.save()
		}
		.disabled(!config.canSave)
		DVMenuCommand("Reload from Disk", shortcut: KeyboardShortcut("r", modifiers: .command),
			help: "Reads config.json again. Asks first if you have unsaved changes.") {
			model.reloadFromDisk()
		}
	}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
	weak var model: AppModel?

	/// Closing the window quits the app, so nothing stays in the Dock or menu bar
	/// while the daemon keeps working.
	/// - Parameter sender: The application.
	/// - Returns: Always true.
	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
		true
	}

	/// Closing the window or quitting with unsaved edits asks first. Cancel reopens
	/// the window with the edits intact, because they live in AppModel and not in the view.
	/// - Parameter sender: The application.
	/// - Returns: Whether to quit now or cancel.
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

	/// Stops a running shortcut recording and closes the XPC connection, which
	/// makes the daemon resume any paused hotkeys at once.
	/// - Parameter notification: The termination notification.
	func applicationWillTerminate(_ notification: Notification) {
		model?.recorder.stop()
		model?.control.invalidate()
	}
}
