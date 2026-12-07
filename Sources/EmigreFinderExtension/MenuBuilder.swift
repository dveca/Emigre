// Role: Builds the Finder context menu from the finder section of config.json.

import AppKit
import EmigreShared

enum MenuCommand {
	case copy((String) -> String)
	// The folder is filled in when the item is chosen.
	case send(FinderRequest)
}

extension DVFinderSync {
	// Finder does not show separators from extensions, so there are none.
	// folder is the folder that was right-clicked.
	func buildMenu(for folder: URL) -> NSMenu {
		commands = []
		let menu = NSMenu(title: "")
		guard config.enabled else { return menu }
		let types = NSPasteboard.general.types ?? []
		let hasFiles = types.contains(.fileURL)

		if config.newFileEnabled {
			// Word Document only while Word is installed.
			var items = config.newFileTypes.filter { $0.isAvailable }.map {
				item($0.title, send(.newFile, type: $0))
			}
			items += templateNames().map {
				item($0, send(.newFromTemplate, template: $0))
			}
			addSubmenu("New File", items, to: menu)
		}
		if config.openHereEnabled && (config.openHereShowOnDesktop || !isDesktop(folder)) {
			// Apps that are not installed are left out.
			let items = config.openApps.compactMap { entry -> NSMenuItem? in
				switch entry {
				case .builtin(let app):
					let id = app.bundleID(terminal: config.terminalBundleID)
					guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
					var name = FileManager.default.displayName(atPath: url.path)
					if name.hasSuffix(".app") {
						name.removeLast(4)
					}
					return item(name, send(.openHere, app: app))
				case .custom(let custom):
					guard custom.applicationURL() != nil else { return nil }
					return item(custom.label, send(.openHere, custom: custom))
				}
			}
			addSubmenu("Open Here", items, to: menu)
		}
		if config.copyPath {
			// The plain path, or single-quoted when it has spaces or shell characters.
			menu.addItem(item("Copy Path", .copy(copyablePath)))
		}
		// Only the types are checked here; EmigreDaemon reads the data.
		if config.pasteAsFile && !hasFiles && types.contains(where: { [.png, .tiff, .string].contains($0) }) {
			menu.addItem(item("Paste Clipboard as File", send(.pasteAsFile)))
		}
		if config.pasteLinks && hasFiles {
			menu.addItem(item("Paste as Symlink", send(.pasteSymlink)))
			menu.addItem(item("Paste as Alias", send(.pasteAlias)))
		}
		if config.newLink {
			addSubmenu("New Link", [
				item("Symlink...", send(.newSymlink)),
				item("Alias...", send(.newAlias))
			], to: menu)
		}
		if config.toggleHiddenFiles {
			menu.addItem(item("Toggle Hidden Files", send(.toggleHiddenFiles)))
		}
		return menu
	}

	private func isDesktop(_ folder: URL) -> Bool {
		let desktop = URL(fileURLWithPath: realHomeDirectory() + "/Desktop").resolvingSymlinksInPath()
		return folder.resolvingSymlinksInPath().standardizedFileURL.path == desktop.standardizedFileURL.path
	}

	private func send(_ action: FinderAction, type: NewFileType? = nil, template: String? = nil,
		app: OpenApp? = nil, custom: CustomApp? = nil) -> MenuCommand {
		.send(FinderRequest(action: action, folder: "", type: type, template: template, app: app,
			custom: custom))
	}

	private func item(_ title: String, _ command: MenuCommand) -> NSMenuItem {
		commands.append(command)
		let item = NSMenuItem(title: title, action: #selector(performCommand(_:)), keyEquivalent: "")
		item.tag = commands.count
		return item
	}

	private func addSubmenu(_ title: String, _ items: [NSMenuItem], to menu: NSMenu) {
		guard !items.isEmpty else { return }
		let submenu = NSMenu(title: title)
		items.forEach(submenu.addItem)
		let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
		parent.submenu = submenu
		menu.addItem(parent)
	}
}
