import Foundation

var verbose = false

// Logs go to stderr, which is unbuffered.
func log(_ message: String) {
	fputs("emigred: " + message + "\n", stderr)
}
