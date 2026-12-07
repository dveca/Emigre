// Role: Builds an empty .docx so Finder can create a Word document.

import Foundation

// An empty Word document: the three parts Word needs ([Content_Types].xml,
// _rels/.rels, word/document.xml) in a ZIP archive without compression. Built
// in code, so it works in the sandbox and needs neither Word nor zip.
public enum MinimalDocx {
	static let parts: [(name: String, text: String)] = [
		("[Content_Types].xml", """
			<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
			<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
			<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
			<Default Extension="xml" ContentType="application/xml"/>\
			<Override PartName="/word/document.xml" \
			ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
			</Types>
			"""),
		("_rels/.rels", """
			<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
			<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
			<Relationship Id="rId1" \
			Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" \
			Target="word/document.xml"/>\
			</Relationships>
			"""),
		("word/document.xml", """
			<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
			<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
			<w:body><w:p/><w:sectPr><w:pgSz w:w="12240" w:h="15840"/>\
			<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/>\
			</w:sectPr></w:body></w:document>
			""")
	]

	/// Builds the empty Word document.
	///
	/// - Returns: The bytes of an empty Word document (a stored ZIP of the parts Word needs).
	public static func data() -> Data {
		ZipWriter.stored(parts.map { ($0.name, Data($0.text.utf8)) })
	}
}

// Writes a ZIP archive whose entries are stored (method 0, no compression).
enum ZipWriter {
	// 1 January 2026, 00:00, so the bytes never depend on the clock.
	private static let dosTime: UInt16 = 0
	private static let dosDate: UInt16 = UInt16((2026 - 1980) << 9 | 1 << 5 | 1)

	private static let crcTable: [UInt32] = (0..<256).map { index -> UInt32 in
		var value = UInt32(index)
		for _ in 0..<8 {
			value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
		}
		return value
	}

	/// Computes a CRC-32.
	///
	/// - Parameter data: The bytes to checksum.
	/// - Returns: The standard CRC-32 that ZIP stores for each entry.
	static func crc32(_ data: Data) -> UInt32 {
		var crc: UInt32 = 0xFFFF_FFFF
		for byte in data {
			crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
		}
		return crc ^ 0xFFFF_FFFF
	}

	/// Appends a little-endian 16-bit value, as ZIP requires.
	/// - Parameters:
	///   - value: The number.
	///   - data: The buffer to append to.
	private static func append16(_ value: UInt16, to data: inout Data) {
		data.append(UInt8(value & 0xFF))
		data.append(UInt8(value >> 8))
	}

	/// Appends a little-endian 32-bit value, as ZIP requires.
	/// - Parameters:
	///   - value: The number.
	///   - data: The buffer to append to.
	private static func append32(_ value: UInt32, to data: inout Data) {
		for shift in stride(from: 0, to: 32, by: 8) {
			data.append(UInt8((value >> UInt32(shift)) & 0xFF))
		}
	}

	/// Builds a ZIP archive of uncompressed entries. The fixed timestamp keeps the
	/// output identical on every run.
	/// - Parameter entries: File names and contents, in archive order.
	/// - Returns: The archive bytes.
	static func stored(_ entries: [(name: String, data: Data)]) -> Data {
		var archive = Data()
		var directory = Data()
		for entry in entries {
			let name = Data(entry.name.utf8)
			let crc = crc32(entry.data)
			let size = UInt32(entry.data.count)
			let offset = UInt32(archive.count)
			// Local file header.
			append32(0x0403_4B50, to: &archive)
			append16(20, to: &archive)
			append16(0, to: &archive)
			append16(0, to: &archive)
			append16(dosTime, to: &archive)
			append16(dosDate, to: &archive)
			append32(crc, to: &archive)
			append32(size, to: &archive)
			append32(size, to: &archive)
			append16(UInt16(name.count), to: &archive)
			append16(0, to: &archive)
			archive.append(name)
			archive.append(entry.data)
			// Central directory entry.
			append32(0x0201_4B50, to: &directory)
			append16(20, to: &directory)
			append16(20, to: &directory)
			append16(0, to: &directory)
			append16(0, to: &directory)
			append16(dosTime, to: &directory)
			append16(dosDate, to: &directory)
			append32(crc, to: &directory)
			append32(size, to: &directory)
			append32(size, to: &directory)
			append16(UInt16(name.count), to: &directory)
			append16(0, to: &directory)
			append16(0, to: &directory)
			append16(0, to: &directory)
			append16(0, to: &directory)
			append32(0, to: &directory)
			append32(offset, to: &directory)
			directory.append(name)
		}
		let directoryOffset = UInt32(archive.count)
		archive.append(directory)
		// End of central directory.
		append32(0x0605_4B50, to: &archive)
		append16(0, to: &archive)
		append16(0, to: &archive)
		append16(UInt16(entries.count), to: &archive)
		append16(UInt16(entries.count), to: &archive)
		append32(UInt32(directory.count), to: &archive)
		append32(directoryOffset, to: &archive)
		append16(0, to: &archive)
		return archive
	}
}
