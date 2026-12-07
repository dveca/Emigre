// Role: Shell quoting helper shared by the daemon and the app.

/// Single-quotes a path for POSIX shells; safe for every character.
/// - Parameter path: Any path.
/// - Returns: The quoted text.
public func shellQuoted(_ path: String) -> String {
	"'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

// Characters that make a path mean something else when pasted into zsh or bash.
private let shellSpecial = Set(" \t\n\"'\\$`!&*()[]{}|;<>?#~^=%")

/// What Copy Path puts on the clipboard: the path as is when a shell would read
/// it unchanged, otherwise single-quoted.
/// - Parameter path: Any path.
/// - Returns: The path to paste.
public func copyablePath(_ path: String) -> String {
	path.isEmpty || path.contains(where: { shellSpecial.contains($0) || $0.isWhitespace })
		? shellQuoted(path) : path
}
