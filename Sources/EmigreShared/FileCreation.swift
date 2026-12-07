// Role: File operations behind the Finder actions, shared with the sandboxed side.

import Foundation

// File operations behind the Finder actions. Nothing here overwrites a file.
public let maxTemplateBytes = 50 * 1024 * 1024
let maxNameAttempts = 1000

public struct FileError: Error, CustomStringConvertible {
	public let description: String
	public init(_ description: String) {
		self.description = description
	}
}

// "untitled.txt", "untitled 2.txt", ... Retries while `create` reports EEXIST.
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

public func createNewFile(_ type: NewFileType, in folder: String, executableScripts: Bool) throws -> URL {
	let script = type == .sh || type == .lua || type == .swift
	return try writeNewFile(initialContents(type), in: folder, base: "untitled", ext: type.rawValue,
		mode: script && executableScripts ? 0o755 : 0o644)
}

// lstat, so a symlink in the templates folder is never followed.
private func regularFileSize(_ path: String) -> Int? {
	var info = stat()
	guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
	return Int(info.st_size)
}

public func templateNames(in directory: String = templatesDirectory) -> [String] {
	let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
	return names.filter { !$0.hasPrefix(".") && regularFileSize(directory + "/" + $0) != nil }
		.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
		.prefix(30).map { $0 }
}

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

public func createSymlink(to target: URL, in folder: String) throws -> URL {
	let name = linkName(for: target, suffix: "link")
	return try createUnique(in: folder, base: name.base, ext: name.ext) { path in
		symlink(target.path, path) == 0 ? 0 : errno
	}
}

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

// "Clipboard 2026-12-05 at 14.03.22": no colons.
public func clipboardBaseName(_ date: Date = Date()) -> String {
	let formatter = DateFormatter()
	formatter.locale = Locale(identifier: "en_US_POSIX")
	formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
	return "Clipboard " + formatter.string(from: date)
}

// The resolved folder, or an error if the request does not name a directory.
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
