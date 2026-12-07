// Role: The Finder Sync extension: adds the menu items and forwards actions.

import AppKit
import EmigreShared
import FinderSync
import os

let logger = Logger(subsystem: "com.donveca.Emigre", category: "finder-extension")

// Builds the menu for a right-click on empty space. It runs sandboxed: it only
// reads the config and writes the clipboard; EmigreDaemon does everything else.
// Several instances can be running at the same time.
@objc(DVFinderSync)
final class DVFinderSync: FIFinderSync {
	var config = FinderConfig()
	// Indexed by menu item tag - 1. Finder copies menu items, and the tag is
	// what survives the copy (representedObject does not).
	var commands: [MenuCommand] = []

	override init() {
		super.init()
		observeVolumes()
	}

	// The menu only appears inside observed folders, so observe every volume.
	private func updateObservedFolders() {
		let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
			options: [.skipHiddenVolumes]) ?? []
		FIFinderSyncController.default().directoryURLs = Set(volumes + [URL(fileURLWithPath: "/")])
	}

	private func observeVolumes() {
		updateObservedFolders()
		let center = NSWorkspace.shared.notificationCenter
		for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
			center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				self?.updateObservedFolders()
			}
		}
	}

	override func menu(for kind: FIMenuKind) -> NSMenu {
		guard kind == .contextualMenuForContainer,
			let folder = FIFinderSyncController.default().targetedURL(), folder.isFileURL else {
			return NSMenu(title: "")
		}
		// Keeps the previous settings while the file is invalid or being saved.
		if let loaded = FinderConfig.load() {
			config = loaded
		}
		return buildMenu(for: folder)
	}

	@objc func performCommand(_ sender: NSMenuItem) {
		let index = sender.tag - 1
		guard commands.indices.contains(index),
			let folder = FIFinderSyncController.default().targetedURL()?.path else {
			logger.error("no command or folder for tag \(sender.tag)")
			NSSound.beep()
			return
		}
		switch commands[index] {
		case .copy(let format):
			NSPasteboard.general.clearContents()
			if !NSPasteboard.general.setString(format(folder), forType: .string) {
				NSSound.beep()
			}
		case .send(var request):
			request.folder = folder
			send(request)
		}
	}
}
