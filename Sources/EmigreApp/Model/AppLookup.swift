// Role: Finds installed apps by bundle ID or name for the Open Here menu.

import AppKit
import EmigreShared
import UniformTypeIdentifiers

// Names, icons and bundle identifiers of apps, for the app lists.
@MainActor
enum AppLookup {
	private static var icons: [String: NSImage] = [:]

	static func url(bundleID: String) -> URL? {
		NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
	}

	// The same lookup the Finder extension uses for a custom Open Here entry.
	static func url(app: String) -> URL? {
		CustomApp(label: "", app: app).applicationURL()
	}

	static func name(_ url: URL) -> String {
		var name = FileManager.default.displayName(atPath: url.path)
		if name.hasSuffix(".app") {
			name.removeLast(4)
		}
		return name
	}

	static func bundleID(_ url: URL) -> String? {
		Bundle(url: url)?.bundleIdentifier
	}

	static func icon(_ url: URL?) -> NSImage {
		guard let url = url else {
			return NSImage(systemSymbolName: "questionmark.app.dashed", accessibilityDescription: "Not installed")
				?? NSImage()
		}
		if let cached = icons[url.path] {
			return cached
		}
		let icon = NSWorkspace.shared.icon(forFile: url.path)
		icons[url.path] = icon
		return icon
	}

	// An open panel for one app, starting in /Applications.
	static func choose(message: String) -> URL? {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.application]
		panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
		panel.canChooseDirectories = false
		panel.allowsMultipleSelection = false
		panel.treatsFilePackagesAsDirectories = false
		panel.message = message
		panel.prompt = "Choose"
		return panel.runModal() == .OK ? panel.url : nil
	}
}
