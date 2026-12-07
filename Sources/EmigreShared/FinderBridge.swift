// Role: XPC protocol between the Finder extension and the daemon.

import Foundation

// XPC contract between the sandboxed extension and the EmigreDaemon LaunchAgent.
// The service name also appears in the LaunchAgent plist and the entitlements.
public let finderServiceName = "com.donveca.Emigre.finder"
public let appBundleID = "com.donveca.Emigre"
// An extension's identifier must start with its host app's identifier.
public let finderExtensionID = appBundleID + ".FinderExtension"
public let installedAppPath = "/Applications/Emigre.app"
public let installedExtensionPath = installedAppPath + "/Contents/PlugIns/EmigreFinderExtension.appex"
// The host app before 1.1. install.sh removes it.
public let legacyAppPath = "/Applications/DVDaemonFinder.app"
public let legacyExtensionID = "com.dveca.DVDaemonFinder.FinderSync"

/// What the sandboxed Finder extension may ask of the daemon.
@objc public protocol FinderBridge {
	/// Performs a Finder request.
	///
	/// - Parameters:
	///   - request: A JSON encoded FinderRequest.
	///   - reply: Receives a JSON encoded FinderReply.
	func perform(_ request: Data, reply: @escaping (Data) -> Void)
}

/// A closed set of actions. Shell strings are never passed.
public enum FinderAction: String, Codable {
	case newFile, newFromTemplate, openHere, pasteAsFile, pasteSymlink, pasteAlias
	case newSymlink, newAlias, toggleHiddenFiles
}

/// One request from the extension: an action and the folder it applies to.
public struct FinderRequest: Codable {
	public var action: FinderAction
	public var folder: String
	public var type: NewFileType?
	public var template: String?
	public var app: OpenApp?
	public var custom: CustomApp?

	/// Creates a request; the optional parameters are the details an action needs.
	/// - Parameters:
	///   - action: What to do.
	///   - folder: The folder it applies to.
	///   - type: The file type, for newFile.
	///   - template: The template name, for newFromTemplate.
	///   - app: The built-in app, for openHere.
	///   - custom: The user-added app, for openHere.
	public init(action: FinderAction, folder: String, type: NewFileType? = nil, template: String? = nil,
		app: OpenApp? = nil, custom: CustomApp? = nil) {
		self.action = action
		self.folder = folder
		self.type = type
		self.template = template
		self.app = app
		self.custom = custom
	}
}

/// The daemon's answer to a FinderRequest.
public struct FinderReply: Codable {
	public var ok: Bool
	public var message: String
	/// Creates a reply.
	///
	/// - Parameters:
	///   - ok: true if the action worked.
	///   - message: A short description for the log.
	public init(ok: Bool, message: String) {
		self.ok = ok
		self.message = message
	}
}
