import AppKit
import DVDaemonShared

// The files in ~/.config/dvdaemon/templates, offered under New File.
enum TemplateStore {
	static var folder: URL {
		URL(fileURLWithPath: templatesDirectory, isDirectory: true)
	}

	// The same list (and limit) the Finder extension shows.
	static func names() -> [String] {
		templateNames()
	}

	static func url(_ name: String) -> URL {
		folder.appendingPathComponent(name)
	}

	static func size(_ name: String) -> Int {
		((try? FileManager.default.attributesOfItem(atPath: url(name).path))?[.size] as? Int) ?? 0
	}

	private static func ensureFolder() throws {
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
	}

	// Copies a regular file of at most 50 MB. Never replaces a template.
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

	// An empty Word document, written by AppKit's own .docx exporter.
	static func createBlankWord() throws -> String {
		let text = NSAttributedString(string: "")
		let data = try text.data(from: NSRange(location: 0, length: 0),
			documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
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

	static func trash(_ name: String) throws {
		try FileManager.default.trashItem(at: url(name), resultingItemURL: nil)
	}
}
