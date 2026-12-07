// Role: An order-preserving JSON parser and writer, so edits keep the file layout.

import Foundation

// An order-preserving JSON tree, used by Emigre.app to edit config.json in
// place. Unlike JSONSerialization it keeps key order, unknown keys, number
// literals (12 stays 12) and whether each object or array was on one line, so
// an unedited file is written back byte for byte (with tab indentation).

public enum JSONPathItem: Equatable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
	case key(String)
	case index(Int)

	public init(stringLiteral value: String) {
		self = .key(value)
	}

	public init(integerLiteral value: Int) {
		self = .index(value)
	}
}

public typealias JSONPath = [JSONPathItem]

public struct JSONMember: Equatable {
	public var key: String
	public var value: JSONNode

	public init(_ key: String, _ value: JSONNode) {
		self.key = key
		self.value = value
	}
}

public struct JSONParseError: Error, CustomStringConvertible {
	public let description: String

	public init(description: String) {
		self.description = description
	}
}

public indirect enum JSONNode: Equatable {
	// inline: true = one line, false = one member per line, nil = decide when writing.
	case object([JSONMember], inline: Bool?)
	case array([JSONNode], inline: Bool?)
	case string(String)
	// The literal as written, so that formatting survives a round trip.
	case number(String)
	case bool(Bool)
	case null

	// MARK: Building

	public static func int(_ value: Int) -> JSONNode {
		.number(String(value))
	}

	public static func double(_ value: Double) -> JSONNode {
		guard value.isFinite else { return .number("0") }
		if value == value.rounded() && abs(value) < 1e15 {
			return .number(String(Int64(value)))
		}
		return .number(String(value))
	}

	public static func strings(_ values: [String]) -> JSONNode {
		.array(values.map { .string($0) }, inline: nil)
	}

	public static func object(_ members: [JSONMember]) -> JSONNode {
		.object(members, inline: nil)
	}

	// MARK: Reading

	public var stringValue: String? {
		if case .string(let value) = self { return value }
		return nil
	}

	public var boolValue: Bool? {
		if case .bool(let value) = self { return value }
		return nil
	}

	public var doubleValue: Double? {
		if case .number(let raw) = self { return Double(raw) }
		return nil
	}

	public var intValue: Int? {
		guard let value = doubleValue, value == value.rounded(), abs(value) < 1e15 else { return nil }
		return Int(value)
	}

	public var arrayValue: [JSONNode]? {
		if case .array(let items, _) = self { return items }
		return nil
	}

	public var members: [JSONMember]? {
		if case .object(let members, _) = self { return members }
		return nil
	}

	public var stringArray: [String]? {
		arrayValue?.compactMap { $0.stringValue }
	}

	public subscript(path: JSONPath) -> JSONNode? {
		get {
			var node: JSONNode? = self
			for item in path {
				switch (item, node) {
				case (.key(let key), .object(let members, _)?):
					node = members.first { $0.key == key }?.value
				case (.index(let index), .array(let items, _)?):
					node = items.indices.contains(index) ? items[index] : nil
				default:
					return nil
				}
			}
			return node
		}
		set {
			set(newValue, at: path[...])
		}
	}

	// nil removes. Missing objects on the way are created; an index past the end
	// appends only when it is exactly the count.
	private mutating func set(_ value: JSONNode?, at path: ArraySlice<JSONPathItem>) {
		guard let first = path.first else {
			self = value ?? .null
			return
		}
		let rest = path.dropFirst()
		switch first {
		case .key(let key):
			var members: [JSONMember] = []
			var inline: Bool? = nil
			if case .object(let existing, let flag) = self {
				members = existing
				inline = flag
			} else if value == nil {
				return
			}
			let position = members.firstIndex { $0.key == key }
			if rest.isEmpty {
				if let value = value {
					if let position = position {
						members[position].value = value
						// Duplicate keys: the edited one wins, so drop the others.
						members = members.enumerated().filter { $0.offset == position || $0.element.key != key }
							.map { $0.element }
					} else {
						members.append(JSONMember(key, value))
					}
				} else {
					members.removeAll { $0.key == key }
				}
			} else {
				if position == nil && value == nil { return }
				var child: JSONNode = position.map { members[$0].value } ?? {
					if case .index = rest.first! { return .array([], inline: nil) }
					return .object([], inline: nil)
				}()
				child.set(value, at: rest)
				if let position = position {
					members[position].value = child
				} else {
					members.append(JSONMember(key, child))
				}
			}
			self = .object(members, inline: inline)
		case .index(let index):
			guard case .array(var items, let inline) = self else { return }
			if rest.isEmpty {
				if let value = value {
					if items.indices.contains(index) {
						items[index] = value
					} else if index == items.count {
						items.append(value)
					}
				} else if items.indices.contains(index) {
					items.remove(at: index)
				}
			} else {
				guard items.indices.contains(index) else { return }
				items[index].set(value, at: rest)
			}
			self = .array(items, inline: inline)
		}
	}

	// MARK: Parsing

	public static func parse(_ data: Data) throws -> JSONNode {
		var parser = Parser(bytes: [UInt8](data))
		// A UTF-8 byte order mark is tolerated (and not written back).
		if parser.bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
			parser.position = 3
		}
		parser.skipWhitespace()
		let node = try parser.value(depth: 0)
		parser.skipWhitespace()
		guard parser.position == parser.bytes.count else {
			throw parser.failure("unexpected text after the end")
		}
		return node
	}

	private struct Parser {
		let bytes: [UInt8]
		var position = 0

		func failure(_ message: String) -> JSONParseError {
			// Report a 1-based line number, which is what an editor shows.
			let line = bytes[..<min(position, bytes.count)].filter { $0 == 0x0A }.count + 1
			return JSONParseError(description: "\(message) (line \(line))")
		}

		mutating func skipWhitespace() {
			while position < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[position]) {
				position += 1
			}
		}

		mutating func expect(_ byte: UInt8, _ what: String) throws {
			skipWhitespace()
			guard position < bytes.count, bytes[position] == byte else { throw failure("expected \(what)") }
			position += 1
		}

		mutating func value(depth: Int) throws -> JSONNode {
			guard depth < 100 else { throw failure("nested too deeply") }
			skipWhitespace()
			guard position < bytes.count else { throw failure("unexpected end of file") }
			switch bytes[position] {
			case UInt8(ascii: "{"):
				return try object(depth: depth)
			case UInt8(ascii: "["):
				return try array(depth: depth)
			case UInt8(ascii: "\""):
				return .string(try string())
			case UInt8(ascii: "t"):
				try literal("true")
				return .bool(true)
			case UInt8(ascii: "f"):
				try literal("false")
				return .bool(false)
			case UInt8(ascii: "n"):
				try literal("null")
				return .null
			default:
				return .number(try number())
			}
		}

		// True when the container from start up to the current position has no line break.
		func isSingleLine(from start: Int) -> Bool {
			!bytes[start..<position].contains(0x0A)
		}

		mutating func object(depth: Int) throws -> JSONNode {
			let start = position
			position += 1
			var members: [JSONMember] = []
			skipWhitespace()
			if position < bytes.count, bytes[position] == UInt8(ascii: "}") {
				position += 1
				return .object(members, inline: isSingleLine(from: start))
			}
			while true {
				skipWhitespace()
				guard position < bytes.count, bytes[position] == UInt8(ascii: "\"") else {
					throw failure("expected a quoted key")
				}
				let key = try string()
				try expect(UInt8(ascii: ":"), "\":\"")
				members.append(JSONMember(key, try value(depth: depth + 1)))
				skipWhitespace()
				guard position < bytes.count else { throw failure("unexpected end of file") }
				if bytes[position] == UInt8(ascii: ",") {
					position += 1
					continue
				}
				try expect(UInt8(ascii: "}"), "\",\" or \"}\"")
				return .object(members, inline: isSingleLine(from: start))
			}
		}

		mutating func array(depth: Int) throws -> JSONNode {
			let start = position
			position += 1
			var items: [JSONNode] = []
			skipWhitespace()
			if position < bytes.count, bytes[position] == UInt8(ascii: "]") {
				position += 1
				return .array(items, inline: isSingleLine(from: start))
			}
			while true {
				items.append(try value(depth: depth + 1))
				skipWhitespace()
				guard position < bytes.count else { throw failure("unexpected end of file") }
				if bytes[position] == UInt8(ascii: ",") {
					position += 1
					continue
				}
				try expect(UInt8(ascii: "]"), "\",\" or \"]\"")
				return .array(items, inline: isSingleLine(from: start))
			}
		}

		mutating func literal(_ word: String) throws {
			let expected = Array(word.utf8)
			guard bytes.count - position >= expected.count,
				Array(bytes[position..<position + expected.count]) == expected else {
				throw failure("unknown word")
			}
			position += expected.count
		}

		mutating func number() throws -> String {
			let start = position
			func digits() -> Int {
				let first = position
				while position < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[position]) {
					position += 1
				}
				return position - first
			}
			if position < bytes.count, bytes[position] == UInt8(ascii: "-") {
				position += 1
			}
			let leadingZero = position < bytes.count && bytes[position] == UInt8(ascii: "0")
			let whole = digits()
			guard whole > 0, !(leadingZero && whole > 1) else { throw failure("invalid number") }
			if position < bytes.count, bytes[position] == UInt8(ascii: ".") {
				position += 1
				guard digits() > 0 else { throw failure("invalid number") }
			}
			if position < bytes.count, bytes[position] == UInt8(ascii: "e") || bytes[position] == UInt8(ascii: "E") {
				position += 1
				if position < bytes.count, bytes[position] == UInt8(ascii: "+") || bytes[position] == UInt8(ascii: "-") {
					position += 1
				}
				guard digits() > 0 else { throw failure("invalid number") }
			}
			return String(decoding: bytes[start..<position], as: UTF8.self)
		}

		mutating func hexQuad() throws -> UInt32 {
			guard bytes.count - position >= 4,
				let value = UInt32(String(decoding: bytes[position..<position + 4], as: UTF8.self), radix: 16) else {
				throw failure("invalid \\u escape")
			}
			position += 4
			return value
		}

		mutating func string() throws -> String {
			position += 1
			var buffer: [UInt8] = []
			while true {
				guard position < bytes.count else { throw failure("unterminated string") }
				let byte = bytes[position]
				position += 1
				if byte == UInt8(ascii: "\"") {
					break
				}
				if byte < 0x20 {
					throw failure("control character in a string")
				}
				guard byte == UInt8(ascii: "\\") else {
					buffer.append(byte)
					continue
				}
				guard position < bytes.count else { throw failure("unterminated string") }
				let escape = bytes[position]
				position += 1
				switch escape {
				case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"):
					buffer.append(escape)
				case UInt8(ascii: "b"):
					buffer.append(0x08)
				case UInt8(ascii: "f"):
					buffer.append(0x0C)
				case UInt8(ascii: "n"):
					buffer.append(0x0A)
				case UInt8(ascii: "r"):
					buffer.append(0x0D)
				case UInt8(ascii: "t"):
					buffer.append(0x09)
				case UInt8(ascii: "u"):
					var code = try hexQuad()
					if (0xD800...0xDBFF).contains(code) {
						guard bytes.count - position >= 6, bytes[position] == UInt8(ascii: "\\"),
							bytes[position + 1] == UInt8(ascii: "u") else {
							throw failure("unpaired surrogate")
						}
						position += 2
						let low = try hexQuad()
						guard (0xDC00...0xDFFF).contains(low) else { throw failure("unpaired surrogate") }
						code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
					}
					guard let scalar = Unicode.Scalar(code) else { throw failure("invalid \\u escape") }
					buffer.append(contentsOf: Array(String(Character(scalar)).utf8))
				default:
					throw failure("invalid escape")
				}
			}
			guard let text = String(bytes: buffer, encoding: .utf8) else { throw failure("invalid UTF-8") }
			return text
		}
	}

	// MARK: Writing

	// Tab indented, with a final line break.
	public func serialized() -> String {
		var out = ""
		JSONNode.write(self, indent: 0, into: &out)
		return out + "\n"
	}

	private static let maxInlineColumns = 100

	private static func tabs(_ count: Int) -> String {
		String(repeating: "\t", count: count)
	}

	public static func quoted(_ text: String) -> String {
		var out = "\""
		for scalar in text.unicodeScalars {
			switch scalar {
			case "\"": out += "\\\""
			case "\\": out += "\\\\"
			case "\n": out += "\\n"
			case "\r": out += "\\r"
			case "\t": out += "\\t"
			case "\u{08}": out += "\\b"
			case "\u{0C}": out += "\\f"
			default:
				if scalar.value < 0x20 {
					out += String(format: "\\u%04x", scalar.value)
				} else {
					out.unicodeScalars.append(scalar)
				}
			}
		}
		return out + "\""
	}

	private var isScalar: Bool {
		switch self {
		case .object, .array: return false
		default: return true
		}
	}

	// Everything on one line, whatever the flags say.
	private static func inlineText(_ node: JSONNode) -> String {
		switch node {
		case .string(let text): return quoted(text)
		case .number(let raw): return raw
		case .bool(let value): return value ? "true" : "false"
		case .null: return "null"
		case .array(let items, _):
			return "[" + items.map(inlineText).joined(separator: ", ") + "]"
		case .object(let members, _):
			if members.isEmpty { return "{}" }
			return "{ " + members.map { quoted($0.key) + ": " + inlineText($0.value) }.joined(separator: ", ") + " }"
		}
	}

	// New containers (flag nil) go on one line when they hold only scalars or
	// arrays of scalars and the line stays short.
	private static func fitsOnOneLine(_ node: JSONNode, indent: Int) -> Bool {
		let children: [JSONNode]
		switch node {
		case .array(let items, let inline):
			if let inline = inline { return inline }
			children = items
		case .object(let members, let inline):
			if let inline = inline { return inline }
			children = members.map { $0.value }
		default:
			return true
		}
		let simple = children.allSatisfy { child in
			child.isScalar || (child.arrayValue?.allSatisfy { $0.isScalar } ?? false)
		}
		return simple && inlineText(node).count + indent * 4 <= maxInlineColumns
	}

	private static func write(_ node: JSONNode, indent: Int, into out: inout String) {
		if node.isScalar || fitsOnOneLine(node, indent: indent) {
			out += inlineText(node)
			return
		}
		switch node {
		case .array(let items, _):
			if items.isEmpty {
				out += "[]"
				return
			}
			out += "[\n"
			for (index, item) in items.enumerated() {
				out += tabs(indent + 1)
				write(item, indent: indent + 1, into: &out)
				out += index < items.count - 1 ? ",\n" : "\n"
			}
			out += tabs(indent) + "]"
		case .object(let members, _):
			if members.isEmpty {
				out += "{}"
				return
			}
			out += "{\n"
			for (index, member) in members.enumerated() {
				out += tabs(indent + 1) + quoted(member.key) + ": "
				write(member.value, indent: indent + 1, into: &out)
				out += index < members.count - 1 ? ",\n" : "\n"
			}
			out += tabs(indent) + "}"
		default:
			out += inlineText(node)
		}
	}
}
