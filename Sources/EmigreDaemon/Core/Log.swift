// Role: Tiny stderr logger for the daemon. launchd captures stderr into the log file.

import Foundation

var verbose = false

// Logs go to stderr, which is unbuffered.
func log(_ message: String) {
	fputs("EmigreDaemon: " + message + "\n", stderr)
}
