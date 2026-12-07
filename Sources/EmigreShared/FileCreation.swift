// Role: File operations behind the Finder actions, shared with the sandboxed side.

import Foundation

// File operations behind the Finder actions. Nothing here overwrites a file.
public let maxTemplateBytes = 50 * 1024 * 1024
let maxNameAttempts = 1000

public struct FileError: Error, CustomStringConvertible {
	public let description: String
	/// Creates a file error.
	///
	/// - Parameter description: The message shown to the user.
	public init(_ description: String) {
		self.description = description
	}
}

/// Creates a file or link with the first free name: "untitled.txt", then
/// "untitled 2.txt", and so on. The callback must fail with EEXIST (not replace)
/// when the name is taken, so nothing is ever overwritten.
/// - Parameters:
///   - folder: The folder to create in.
///   - base: The name without extension.
///   - ext: The extension without a dot, or empty.
///   - create: Tries to create the path; returns 0 or an errno value.
/// - Returns: The URL that was created.
/// - Throws: FileError on any error other than a name clash, or after too many clashes.
private func createUnique(in folder: String, base: String, ext: String,
	_ create: (String) -> Int32) throws -> URL {
	for index in 1...maxNameAttempts {
		var name = index == 1 ? base : "\(base) \(index)"
		if !ext.isEmpty {
			name += "." + ext
		}
		let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
		let code = create(url.path)
		if code == 0 { return url }
		if code != EEXIST {
			throw FileError("cannot create \(url.path): \(String(cString: strerror(code)))")
		}
	}
	throw FileError("too many files named \(base) in \(folder)")
}

/// Writes a new file with O_EXCL, so an existing file is never replaced.
/// - Parameters:
///   - data: The contents.
///   - folder: The folder to create in.
///   - base: The name without extension.
///   - ext: The extension without a dot, or empty.
///   - mode: The permission bits.
/// - Returns: The new file.
/// - Throws: FileError if it cannot be created.
public func writeNewFile(_ data: Data, in folder: String, base: String, ext: String, mode: mode_t = 0o644) throws -> URL {
	try createUnique(in: folder, base: base, ext: ext) { path in
		let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, mode)
		if descriptor < 0 { return errno }
		let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
		do {
			try handle.write(contentsOf: data)
		} catch {
			unlink(path)
			return EIO
		}
		return 0
	}
}

/// Gives the starting bytes of a new file.
///
/// - Parameter type: The kind of new file.
/// - Returns: The starting bytes: empty, a shebang line, or a minimal valid document.
public func initialContents(_ type: NewFileType) -> Data {
	switch type {
	case .txt, .md:
		return Data()
	case .rtf:
		return Data("{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0 Helvetica;}}\\f0\\fs24 }\n".utf8)
	case .sh:
		return Data("#!/bin/zsh\n\n".utf8)
	case .lua:
		return Data("#!/usr/bin/env lua\n\n".utf8)
	case .swift:
		return Data("#!/usr/bin/env swift\n\n".utf8)
	case .docx:
		return MinimalDocx.data()
	case .zip:
		// An end-of-central-directory record is a complete empty archive.
		return Data([0x50, 0x4B, 0x05, 0x06] + [UInt8](repeating: 0, count: 18))
	}
}

/// Creates "untitled.<type>" (or the next free name).
/// - Parameters:
///   - type: The kind of file.
///   - folder: The folder to create in.
///   - executableScripts: true to make shell, Lua and Swift scripts executable.
/// - Returns: The new file.
/// - Throws: FileError if it cannot be created.
public func createNewFile(_ type: NewFileType, in folder: String, executableScripts: Bool) throws -> URL {
	let script = type == .sh || type == .lua || type == .swift
	return try writeNewFile(initialContents(type), in: folder, base: "untitled", ext: type.rawValue,
		mode: script && executableScripts ? 0o755 : 0o644)
}

/// Measures a regular file without following symlinks.
///
/// - Parameter path: A path to test.
/// - Returns: The size in bytes if it is a regular file, otherwise nil.
private func regularFileSize(_ path: String) -> Int? {
	var info = stat()
	guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
	return Int(info.st_size)
}

/// Lists the templates that can be offered in the menu.
/// - Parameter directory: The templates folder.
/// - Returns: At most 30 regular, non-hidden file names in Finder order.
public func templateNames(in directory: String = templatesDirectory) -> [String] {
	let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
	return names.filter { !$0.hasPrefix(".") && regularFileSize(directory + "/" + $0) != nil }
		.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
		.prefix(30).map { $0 }
}

/// Copies a template into a folder under a free name.
/// - Parameters:
///   - name: The template's file name (no path).
///   - folder: The folder to create in.
///   - templates: The templates folder.
/// - Returns: The new file.
/// - Throws: FileError for an invalid, missing, oversized or unreadable template.
public func createFromTemplate(_ name: String, in folder: String, templates: String = templatesDirectory) throws -> URL {
	guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\0") else {
		throw FileError("invalid template name")
	}
	let source = templates + "/" + name
	guard let size = regularFileSize(source), size <= maxTemplateBytes else {
		throw FileError("template is missing, not a regular file, or too large: \(name)")
	}
	let file = name as NSString
	let url = try createUnique(in: folder, base: file.deletingPathExtension, ext: file.pathExtension) { path in
		copyfile(source, path, nil, copyfile_flags_t(COPYFILE_CLONE)) == 0 ? 0 : errno
	}
	// A clone keeps the template's dates; the new file should look new.
	utimes(url.path, nil)
	return url
}

/// Picks a name for a new link.
///
/// - Parameters:
///   - target: What the link points at.
///   - suffix: "link" or "alias".
/// - Returns: The base name and extension for the new link, such as "report link" + "pdf".
private func linkName(for target: URL, suffix: String) -> (base: String, ext: String) {
	let name = target.lastPathComponent == "/" ? "root" : target.lastPathComponent
	var isDirectory: ObjCBool = false
	_ = FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory)
	let file = name as NSString
	if isDirectory.boolValue || file.deletingPathExtension.isEmpty {
		return ("\(name) \(suffix)", "")
	}
	return ("\(file.deletingPathExtension) \(suffix)", file.pathExtension)
}

/// Creates a symbolic link to a target.
/// - Parameters:
///   - target: What the link points at.
///   - folder: The folder to create it in.
/// - Returns: The link.
/// - Throws: FileError if it cannot be created.
public func createSymlink(to target: URL, in folder: String) throws -> URL {
	let name = linkName(for: target, suffix: "link")
	return try createUnique(in: folder, base: name.base, ext: name.ext) { path in
		symlink(target.path, path) == 0 ? 0 : errno
	}
}

/// Creates a Finder alias (a bookmark file) to a target.
/// - Parameters:
///   - target: What the alias points at.
///   - folder: The folder to create it in.
/// - Returns: The alias file.
/// - Throws: FileError or the system's error if the bookmark cannot be made or written.
public func createAlias(to target: URL, in folder: String) throws -> URL {
	let bookmark = try target.bookmarkData(options: .suitableForBookmarkFile,
		includingResourceValuesForKeys: nil, relativeTo: nil)
	// writeBookmarkData overwrites, so write aside and rename without replacing.
	let temporary = URL(fileURLWithPath: folder).appendingPathComponent(".emigre-alias-\(UUID().uuidString)")
	try URL.writeBookmarkData(bookmark, to: temporary)
	defer { unlink(temporary.path) }
	let name = linkName(for: target, suffix: "alias")
	return try createUnique(in: folder, base: name.base, ext: name.ext) { path in
		if renamex_np(temporary.path, path, UInt32(RENAME_EXCL)) == 0 { return 0 }
		let code = errno
		guard code == ENOTSUP else { return code }
		// Volumes without exclusive rename (SMB, exFAT).
		var info = stat()
		if lstat(path, &info) == 0 { return EEXIST }
		return rename(temporary.path, path) == 0 ? 0 : errno
	}
}

/// Names a pasted clipboard file.
///
/// - Parameter date: The time to name.
/// - Returns: A name like "Clipboard 2026-12-05 at 14.03.22"; no colons, which Finder shows as slashes.
public func clipboardBaseName(_ date: Date = Date()) -> String {
	let formatter = DateFormatter()
	formatter.locale = Locale(identifier: "en_US_POSIX")
	formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
	return "Clipboard " + formatter.string(from: date)
}

/// Checks that a request names a real folder, so a crafted path cannot reach
/// another place through symlinks or "..".
/// - Parameter path: An absolute path from a request.
/// - Returns: The path with symlinks resolved.
/// - Throws: FileError if it is not an existing folder.
public func validatedFolder(_ path: String) throws -> String {
	guard path.hasPrefix("/"), !path.contains("\0"), let resolved = realpath(path, nil) else {
		throw FileError("not an existing folder: \(path)")
	}
	defer { free(resolved) }
	let result = String(cString: resolved)
	var info = stat()
	guard stat(result, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else {
		throw FileError("not a folder: \(path)")
	}
	return result
}
