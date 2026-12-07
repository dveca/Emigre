// Role: Asks Finder (via Apple events) which folder its front window shows.

import AppKit
import ApplicationServices

private let frontWindowScript = """
tell application "Finder"
	if (count of Finder windows) is 0 then return POSIX path of (desktop as alias)
	return POSIX path of (target of front Finder window as alias)
end tell
"""

/// Finds the folder shown by the front Finder window, or nil if Finder is not in
/// front or the window has no folder. Call on the main thread; answers there too.
/// - Parameter completion: Receives the folder path, or nil if there is none.
func activeFinderFolder(_ completion: @escaping (String?) -> Void) {
	guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.finder" else {
		completion(nil)
		return
	}
	if let path = accessibilityFolder(app.processIdentifier) {
		if verbose {
			log("finder: folder from AXDocument")
		}
		completion(path)
		return
	}
	// Needs Automation permission; the prompt must not block the main thread.
	DispatchQueue.global(qos: .userInitiated).async {
		let path = scriptedFolder()
		DispatchQueue.main.async { completion(path) }
	}
}

/// Reads the front window's AXDocument, which is a file URL for a folder window.
/// Fast and needs no Automation permission, so it is tried first.
/// - Parameter pid: The process ID of Finder.
/// - Returns: The folder path, or nil if the window has no file URL.
private func accessibilityFolder(_ pid: pid_t) -> String? {
	let app = AXUIElementCreateApplication(pid)
	AXUIElementSetMessagingTimeout(app, 0.5)
	var window: CFTypeRef?
	guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
		let element = window, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
	var document: CFTypeRef?
	guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXDocumentAttribute as CFString,
		&document) == .success,
		let text = document as? String, let url = URL(string: text), url.isFileURL else { return nil }
	return url.path
}

/// Asks Finder through osascript. Blocks until the script ends (a permission
/// prompt can take a while), so call it off the main thread.
/// - Returns: The folder path without a trailing slash, or nil on failure.
private func scriptedFolder() -> String? {
	let process = Process()
	process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
	process.arguments = ["-e", frontWindowScript]
	let output = Pipe()
	process.standardOutput = output
	process.standardInput = FileHandle.nullDevice
	do {
		try process.run()
	} catch {
		log("warning: finder: cannot run osascript: \(error.localizedDescription)")
		return nil
	}
	let data = output.fileHandleForReading.readDataToEndOfFile()
	process.waitUntilExit()
	guard process.terminationStatus == 0 else {
		log("warning: finder: cannot read the front window; check Privacy & Security > Automation")
		return nil
	}
	// osascript appends a newline, and a folder alias ends in a slash; the
	// root "/" is the one path that keeps its slash.
	var path = String(decoding: data, as: UTF8.self)
	if path.hasSuffix("\n") {
		path.removeLast()
	}
	if path.count > 1 && path.hasSuffix("/") {
		path.removeLast()
	}
	return path.isEmpty ? nil : path
}
