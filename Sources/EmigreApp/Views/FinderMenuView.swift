// Role: The Finder Menu pane: new file types, Open Here targets and options.

import AppKit
import EmigreShared
import SwiftUI

struct FinderMenuView: View {
	@EnvironmentObject private var config: ConfigDocument
	// View state in an ObservableObject: @State is a macro that the Command Line
	// Tools cannot expand.
	@StateObject private var state = FinderViewState()
	@Environment(\.theme) private var theme

	private let finder = FinderConfig()

	/// The New File, Templates and Open Here sections.
	var body: some View {
		PaneScroll {
			newFileSection
			templatesSection
			openHereSection
			DVSection("Other Items", footer: "Changes apply the next time you right-click; no Finder restart needed.") {
				DVToggle("Copy Path", isOn: config.boolBinding(["finder", "copyPath"]) { true },
					help: "Adds a Copy Path item that copies the folder's path. A path with spaces or shell characters ($, !, quotes, parentheses...) is wrapped in single quotes, so it can be pasted into Terminal as is.",
					caption: "Plain path, or 'single-quoted' when needed")
				DVToggle("Paste Clipboard as File", isOn: config.boolBinding(["finder", "pasteAsFile"]) { true },
					help: "When the clipboard holds an image or text (not files), saves it as a timestamped .png or .txt in the folder.",
					caption: "Saves copied images or text as a file")
				DVToggle("Paste as Symlink / Alias",
					isOn: config.boolBinding(["finder", "pasteLinks"]) { config.finderLinksDefault },
					help: "When files are copied, adds Paste as Symlink and Paste as Alias, which create links to them in the folder. Written as finder.pasteLinks.",
					caption: "Shown only when files are copied")
				DVToggle("New Link", isOn: config.boolBinding(["finder", "newLink"]) { config.finderLinksDefault },
					help: "Adds a New Link submenu that asks for a file or folder and creates a symlink or alias to it. Written as finder.newLink.",
					caption: "Pick a target, then make a symlink or alias")
				DVToggle("Toggle Hidden Files", isOn: config.boolBinding(["finder", "toggleHiddenFiles"]) { true },
					help: "Adds an item that shows or hides hidden files, by sending Finder its own Cmd+Shift+. shortcut. Needs Device Control and Data Access for EmigreDaemon.",
					caption: "Same as Cmd+Shift+. in Finder")
			}
		}
		.onAppear {
			state.templates = TemplateStore.names()
		}
	}

	// MARK: New File

	/// The file types offered in the New File submenu and the options for new files.
	private var newFileSection: some View {
		DVSection("New File") {
			DVToggle("New File submenu", isOn: config.boolBinding(["finder", "newFile", "enabled"]) { true },
				help: "Adds a New File submenu with the file types and templates below.",
				caption: "Create files in the folder you right-clicked")
			let enabled = config.newFileTypes
			ForEach(Array(enabled.enumerated()), id: \.element) { index, type in
				HStack(spacing: 8) {
					DVToggle(type.title, isOn: Binding(get: { true }, set: { _ in
						config.setNewFileTypes(enabled.filter { $0 != type })
					}),
						help: "Shown in the New File submenu, in this order. Turn off to remove it."
							+ (type == .docx ? " A minimal, valid Word document; listed only while Microsoft Word is installed." : ""),
						caption: type.isAvailable ? "In the menu, position \(index + 1)"
							: "Position \(index + 1); hidden: Microsoft Word is not installed")
					DVButton("Move Up", systemImage: "chevron.up", iconOnly: true, placement: .trailing,
						help: "Moves \(type.title) up in the submenu.", caption: "Up") {
						var list = enabled
						list.swapAt(index, index - 1)
						config.setNewFileTypes(list)
					}
					.disabled(index == 0)
					DVButton("Move Down", systemImage: "chevron.down", iconOnly: true, placement: .trailing,
						help: "Moves \(type.title) down in the submenu.", caption: "Down") {
						var list = enabled
						list.swapAt(index, index + 1)
						config.setNewFileTypes(list)
					}
					.disabled(index >= enabled.count - 1)
				}
			}
			ForEach(NewFileType.allCases.filter { !enabled.contains($0) }, id: \.self) { type in
				DVToggle(type.title, isOn: Binding(get: { false }, set: { _ in
					config.setNewFileTypes(enabled + [type])
				}),
					help: "Not in the New File submenu. Turn on to add it at the end.",
					caption: "Not in the menu")
			}
			DVToggle("Rename after creating", isOn: config.boolBinding(["finder", "newFile", "renameAfterCreate"]) { true },
				help: "After a file is created, Finder selects it and starts editing its name, as if you pressed Return. Needs Device Control and Data Access for EmigreDaemon.",
				caption: "Start editing the new file's name")
			DVToggle("Executable scripts", isOn: config.boolBinding(["finder", "newFile", "executableScripts"]) { true },
				help: "New .sh, .lua and .swift files get execute permission (mode 755) and a #! line.",
				caption: "chmod +x for .sh, .lua and .swift")
		}
	}

	// MARK: Templates

	/// The templates in ~/.config/emigre/templates, with add, create and remove.
	private var templatesSection: some View {
		DVSection("Templates", footer: "Templates take effect at once; they are files, not config settings, so there is nothing to save.") {
			if state.templates.isEmpty {
				Hint("No templates yet. Any regular file in the templates folder appears in New File, for example a .docx or .xlsx.")
			}
			ForEach(state.templates, id: \.self) { name in
				HStack(spacing: 10) {
					Image(nsImage: NSWorkspace.shared.icon(forFile: TemplateStore.url(name).path))
						.resizable()
						.frame(width: 28, height: 28)
					VStack(alignment: .leading, spacing: 1) {
						Text(name).foregroundStyle(theme.primaryText)
						Hint(ByteCountFormatter.string(fromByteCount: Int64(TemplateStore.size(name)), countStyle: .file))
					}
					Spacer(minLength: 8)
					DVButton("Reveal", systemImage: "magnifyingglass", iconOnly: true, placement: .trailing,
						help: "Shows \(name) in Finder.", caption: "Reveal") {
						NSWorkspace.shared.activateFileViewerSelecting([TemplateStore.url(name)])
					}
					DVButton("Move to Trash", systemImage: "trash", iconOnly: true, placement: .trailing,
						help: "Moves \(name) to the Trash; it leaves the New File submenu.", caption: "Trash") {
						runTemplate { try TemplateStore.trash(name); return "Moved \(name) to the Trash." }
					}
				}
			}
			HStack(spacing: 12) {
				DVButton("Add Template...", systemImage: "plus",
					help: "Copies a file you choose into ~/.config/emigre/templates. New File then makes copies of it. At most 50 MB.",
					caption: "Copy a file in as a template") {
					addTemplate()
				}
				DVButton("Create Blank Word (.docx) Template", systemImage: "doc.richtext",
					help: "Writes an empty Word document into the templates folder, as a starting point you can open in Word and change (fonts, margins, letterhead). New File then offers it next to Word Document (.docx).",
					caption: "Adds Word Document.docx") {
					runTemplate { "Created \(try TemplateStore.createBlankWord())." }
				}
			}
			DVButton("Open Templates Folder", systemImage: "folder",
				help: "Opens ~/.config/emigre/templates in Finder. Files you put there appear in New File (30 at most, sorted by name).",
				caption: "~/.config/emigre/templates") {
				try? FileManager.default.createDirectory(at: TemplateStore.folder, withIntermediateDirectories: true)
				NSWorkspace.shared.open(TemplateStore.folder)
			}
			if let message = state.templateMessage {
				Text(message).font(.caption).foregroundStyle(state.templateFailed ? theme.danger : theme.secondaryText)
			}
		}
	}

	/// Runs a template operation and shows its result.
	/// - Parameter body: Does the work; returns a message or throws.
	private func runTemplate(_ body: () throws -> String) {
		do {
			state.templateMessage = try body()
			state.templateFailed = false
		} catch {
			state.templateMessage = "\(error)"
			state.templateFailed = true
		}
		state.templates = TemplateStore.names()
	}

	/// Shows an open panel and copies the chosen file into the templates folder.
	private func addTemplate() {
		let panel = NSOpenPanel()
		panel.canChooseFiles = true
		panel.canChooseDirectories = false
		panel.allowsMultipleSelection = false
		panel.message = "Choose a file to offer under New File."
		panel.prompt = "Add Template"
		guard panel.runModal() == .OK, let url = panel.url else { return }
		runTemplate { "Added \(try TemplateStore.add(from: url))." }
	}

	// MARK: Open Here

	private static let terminals: [(id: String, name: String)] = [
		("com.apple.Terminal", "Terminal"), ("com.googlecode.iterm2", "iTerm2"),
		("com.mitchellh.ghostty", "Ghostty"), ("dev.warp.Warp-Stable", "Warp"),
		("net.kovidgoyal.kitty", "kitty")
	]

	/// The terminals the user can pick for Open Terminal Here.
	private var terminalOptions: [DVPickerOption<String>] {
		let current = config.root[["finder", "openHere", "terminalBundleID"]]?.stringValue ?? finder.terminalBundleID
		var options = Self.terminals.filter { AppLookup.url(bundleID: $0.id) != nil || $0.id == current }
			.map { DVPickerOption(value: $0.id, title: $0.name) }
		if !options.contains(where: { $0.value == current }) {
			let name = AppLookup.url(bundleID: current).map(AppLookup.name) ?? current
			options.append(DVPickerOption(value: current, title: name))
		}
		return options
	}

	/// The apps in the Open Here submenu and the terminal choice.
	private var openHereSection: some View {
		DVSection("Open Here", footer: "Apps that are not installed are left out of the menu. Removing a built-in entry excludes it.") {
			DVToggle("Open Here submenu", isOn: config.boolBinding(["finder", "openHere", "enabled"]) { true },
				help: "Adds an Open Here submenu that opens the folder you right-clicked in one of the apps below.",
				caption: "Open the folder in another app")
			DVToggle("Show on the Desktop", isOn: config.boolBinding(["finder", "openHere", "showOnDesktop"]) { false },
				help: "When off, Open Here is left out when you right-click inside your Desktop folder (~/Desktop), where it is rarely wanted. Written as finder.openHere.showOnDesktop.",
				caption: "Off: hidden when the folder is ~/Desktop")
			DVPicker("Terminal app", selection: config.stringBinding(["finder", "openHere", "terminalBundleID"],
				finder.terminalBundleID), options: terminalOptions,
				help: "The app behind the built-in Terminal entry, and behind the Open Terminal Here hotkey. Only installed terminals are listed.",
				caption: "Used by the Terminal entry")
			DVButton("Choose Other Terminal...", systemImage: "app.badge",
				help: "Pick any app (starting in /Applications) to use as the terminal; its bundle identifier is saved as terminalBundleID.",
				caption: "Any app that opens folders") {
				guard let url = AppLookup.choose(message: "Choose the terminal app for Open Here."),
					let id = AppLookup.bundleID(url) else { return }
				config.stringBinding(["finder", "openHere", "terminalBundleID"], finder.terminalBundleID).wrappedValue = id
			}
			let nodes = config.openApps
			ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
				OpenAppRow(node: node, index: index, count: nodes.count, nodes: nodes)
			}
			let missing = OpenApp.allCases.filter { app in !nodes.contains(.string(app.rawValue)) }
			if !missing.isEmpty {
				HStack(spacing: 12) {
					ForEach(missing, id: \.self) { app in
						DVButton("Add \(OpenAppRow.builtinName(app))", systemImage: "plus",
							help: "Puts the built-in \(OpenAppRow.builtinName(app)) entry back at the end of the submenu.",
							caption: "Built-in entry") {
							config.setOpenApps(nodes + [.string(app.rawValue)])
						}
					}
				}
			}
			DVButton("Add Custom App...", systemImage: "plus.app",
				help: "Choose any app (starting in /Applications). The folder is opened with it, like open -a. Saved as { \"label\", \"app\" } with the app's bundle identifier.",
				caption: "Any app; label is editable") {
				addCustomApp(to: nodes)
			}
			if let message = state.appMessage {
				Text(message).font(.caption).foregroundStyle(theme.danger)
			}
		}
	}

	/// Asks for an app and appends it as a custom Open Here entry.
	/// - Parameter nodes: The current entries.
	private func addCustomApp(to nodes: [JSONNode]) {
		state.appMessage = nil
		guard let url = AppLookup.choose(message: "Choose an app to open folders with.") else { return }
		let app = AppLookup.bundleID(url) ?? url.path
		let entry = JSONNode.object([
			JSONMember("label", .string(AppLookup.name(url))),
			JSONMember("app", .string(app))
		])
		guard !nodes.contains(where: { $0[["app"]]?.stringValue == app }) else {
			state.appMessage = "\(AppLookup.name(url)) is already in the list."
			return
		}
		config.setOpenApps(nodes + [entry])
	}
}

@MainActor
private final class FinderViewState: ObservableObject {
	@Published var templates: [String] = TemplateStore.names()
	@Published var templateMessage: String?
	@Published var templateFailed = false
	@Published var appMessage: String?
}

private struct OpenAppRow: View {
	let node: JSONNode
	let index: Int
	let count: Int
	let nodes: [JSONNode]
	@EnvironmentObject private var config: ConfigDocument
	@Environment(\.theme) private var theme

	/// Gives a built-in app its menu name.
	///
	/// - Parameter app: A built-in Open Here app.
	/// - Returns: Its display name.
	static func builtinName(_ app: OpenApp) -> String {
		switch app {
		case .terminal: return "Terminal"
		case .vscode: return "VS Code"
		case .xcode: return "Xcode"
		}
	}

	/// Stores the edited entry list.
	///
	/// - Parameter newNodes: The new entries, in menu order.
	private func replace(_ newNodes: [JSONNode]) {
		config.setOpenApps(newNodes)
	}

	/// One Open Here entry with reorder and remove buttons.
	var body: some View {
		HStack(spacing: 10) {
			content
			Spacer(minLength: 8)
			DVButton("Move Up", systemImage: "chevron.up", iconOnly: true, placement: .trailing,
				help: "Moves this entry up in the Open Here submenu.", caption: "Up") {
				var list = nodes
				list.swapAt(index, index - 1)
				replace(list)
			}
			.disabled(index == 0)
			DVButton("Move Down", systemImage: "chevron.down", iconOnly: true, placement: .trailing,
				help: "Moves this entry down in the Open Here submenu.", caption: "Down") {
				var list = nodes
				list.swapAt(index, index + 1)
				replace(list)
			}
			.disabled(index >= count - 1)
			DVButton("Remove", systemImage: "minus.circle", iconOnly: true, placement: .trailing,
				help: "Removes this entry from the Open Here submenu (built-ins can be added back).", caption: "Remove") {
				var list = nodes
				list.remove(at: index)
				replace(list)
			}
		}
	}

	/// The entry's icon, name and status.
	@ViewBuilder
	private var content: some View {
		if let name = node.stringValue, let app = OpenApp(rawValue: name) {
			let terminal = config.root[["finder", "openHere", "terminalBundleID"]]?.stringValue ?? "com.apple.Terminal"
			let url = AppLookup.url(bundleID: app.bundleID(terminal: terminal))
			icon(url)
			VStack(alignment: .leading, spacing: 1) {
				Text(url.map(AppLookup.name) ?? Self.builtinName(app)).foregroundStyle(theme.primaryText)
				Hint("Built-in \"\(name)\"" + (url == nil ? " - not installed, hidden from the menu" : ""))
			}
		} else if let app = node[["app"]]?.stringValue {
			let url = AppLookup.url(app: app)
			icon(url)
			DVTextField("Label", text: Binding(
				get: { node[["label"]]?.stringValue ?? "" },
				set: { text in
					var list = nodes
					list[index][["label"]] = .string(text)
					replace(list)
				}),
				help: "The title of this entry in the Open Here submenu.",
				caption: app + (url == nil ? " - not installed, hidden from the menu" : ""))
		} else {
			icon(nil)
			VStack(alignment: .leading, spacing: 1) {
				Text("Unknown entry").foregroundStyle(theme.primaryText)
				Hint("Not understood by EmigreDaemon; fix or remove it.")
			}
		}
	}

	/// Draws an app icon for a row.
	///
	/// - Parameter url: The app, or nil if it is not installed.
	/// - Returns: The app icon, dimmed when the app is missing.
	private func icon(_ url: URL?) -> some View {
		Image(nsImage: AppLookup.icon(url))
			.resizable()
			.frame(width: 28, height: 28)
	}
}
