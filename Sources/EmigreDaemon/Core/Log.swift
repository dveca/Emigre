import Foundation

var verbose = false

// Logs go to stderr, which is unbuffered.
func log(_ message: String) {
	fputs("EmigreDaemon: " + message + "\n", stderr)
}
