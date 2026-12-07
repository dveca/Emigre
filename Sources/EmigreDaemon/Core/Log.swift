// Role: Tiny stderr logger for the daemon. launchd captures stderr into the log file.

import Foundation

var verbose = false

/// Writes one line to stderr, which launchd sends to the error log file.
/// - Parameter message: The text to write.
func log(_ message: String) {
	fputs("EmigreDaemon: " + message + "\n", stderr)
}
