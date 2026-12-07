// Role: Finds installed apps by bundle ID or name for the Open Here menu.

import AppKit
import EmigreShared
import UniformTypeIdentifiers

// Names, icons and bundle identifiers of apps, for the app lists.
@MainActor
enum AppLookup {
	private static var icons: [String: NSImage] = [:]

	/// Finds an app by bundle identifier.
	///
	/// - Parameter bundleID: A bundle identifier.
	/// - Returns: The app's location, or nil if it is not installed.
	static func url(bundleID: String) -> URL? {
		NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
	}

	/// Uses the same lookup as the Finder extension for a custom Open Here entry.
	/// - Parameter app: A name, bundle identifier or .app path.
	/// - Returns: The app's location, or nil if it is not installed.
	static func url(app: String) -> URL? {
		CustomApp(label: "", app: app).applicationURL()
	}

	/// Gets an app's display name.
	///
	/// - Parameter url: An app bundle.
	/// - Returns: The name Finder shows, without ".app".
	static func name(_ url: URL) -> String {
		var name = FileManager.default.displayName(atPath: url.path)
		if name.hasSuffix(".app") {
			name.removeLast(4)
		}
		return name
	}

	/// Gets an app's bundle identifier.
	///
	/// - Parameter url: An app bundle.
	/// - Returns: Its bundle identifier, or nil if it has none.
	static func bundleID(_ url: URL) -> String? {
		Bundle(url: url)?.bundleIdentifier
	}

	/// Gets an app icon for the lists.
	///
	/// - Parameter url: An app bundle, or nil for an app that is not installed.
	/// - Returns: The app icon (cached), or a placeholder symbol.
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

	/// Shows an open panel for one app, starting in /Applications.
	/// - Parameter message: The text shown in the panel.
	/// - Returns: The chosen app, or nil if the user cancelled.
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
