// Role: Reads and writes the file templates used by the Finder New File menu.

import AppKit
import EmigreShared

// The files in ~/.config/emigre/templates, offered under New File.
enum TemplateStore {
	/// The templates folder.
	static var folder: URL {
		URL(fileURLWithPath: templatesDirectory, isDirectory: true)
	}

	/// The same list (and limit of 30) the Finder extension shows.
	/// - Returns: The template file names.
	static func names() -> [String] {
		templateNames()
	}

	/// Locates a template.
	///
	/// - Parameter name: A template file name.
	/// - Returns: Its location in the templates folder.
	static func url(_ name: String) -> URL {
		folder.appendingPathComponent(name)
	}

	/// Gets the size of a template.
	///
	/// - Parameter name: A template file name.
	/// - Returns: Its size in bytes, or 0 if unreadable.
	static func size(_ name: String) -> Int {
		((try? FileManager.default.attributesOfItem(atPath: url(name).path))?[.size] as? Int) ?? 0
	}

	/// Creates the templates folder if needed.
	/// - Throws: The file system error.
	private static func ensureFolder() throws {
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
	}

	/// Copies a regular file of at most 50 MB. Never replaces a template.
	/// - Parameter source: The file to copy.
	/// - Returns: The template's name.
	/// - Throws: FileError for a bad source or a name clash.
	static func add(from source: URL) throws -> String {
		var info = stat()
		guard lstat(source.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
			throw FileError("\(source.lastPathComponent) is not a regular file")
		}
		guard Int(info.st_size) <= maxTemplateBytes else {
			throw FileError("\(source.lastPathComponent) is larger than 50 MB")
		}
		let name = source.lastPathComponent
		guard !name.hasPrefix(".") else { throw FileError("hidden files cannot be templates") }
		try ensureFolder()
		let target = url(name)
		guard !FileManager.default.fileExists(atPath: target.path) else {
			throw FileError("a template named \(name) already exists")
		}
		try FileManager.default.copyItem(at: source, to: target)
		return name
	}

	/// Writes an empty Word document, the same minimal file as New File > Word Document.
	/// - Returns: The template's name, numbered if one exists.
	/// - Throws: The file system error.
	static func createBlankWord() throws -> String {
		let data = MinimalDocx.data()
		try ensureFolder()
		var name = "Word Document.docx"
		var index = 2
		while FileManager.default.fileExists(atPath: url(name).path) {
			name = "Word Document \(index).docx"
			index += 1
		}
		try data.write(to: url(name), options: .withoutOverwriting)
		return name
	}

	/// Moves a template to the Trash.
	/// - Parameter name: The template's file name.
	/// - Throws: The file system error.
	static func trash(_ name: String) throws {
		try FileManager.default.trashItem(at: url(name), resultingItemURL: nil)
	}
}
