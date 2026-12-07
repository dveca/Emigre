// Role: Runs helper processes (launchctl, osascript, EmigreDaemon --check-config)
//	without a shell and returns their output.

import Foundation

struct ProcessResult {
	var status: Int32
	var output: String
	var error: String

	/// true if the process exited with status 0.
	var ok: Bool {
		status == 0
	}

	/// Both streams, trimmed, for messages shown to the user.
	var text: String {
		[output, error].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }.joined(separator: "\n")
	}
}

private final class Box<Value>: @unchecked Sendable {
	var value: Value
	/// Creates a box holding a value.
	///
	/// - Parameter value: The initial value.
	init(_ value: Value) {
		self.value = value
	}
}

// Runs a command line tool off the main thread. Used for launchctl, pluginkit,
// osascript and EmigreDaemon --check-config; never through a shell.
enum ProcessRunner {
	static let launchctl = "/bin/launchctl"
	static let pluginkit = "/usr/bin/pluginkit"

	/// Runs a tool without a shell, so no argument is ever interpreted.
	/// - Parameters:
	///   - path: The absolute path of the executable.
	///   - arguments: Its arguments.
	///   - timeout: Seconds before the process is terminated.
	/// - Returns: The exit status and both output streams.
	static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 15) async -> ProcessResult {
		await withCheckedContinuation { continuation in
			DispatchQueue.global(qos: .userInitiated).async {
				continuation.resume(returning: runNow(path, arguments, timeout: timeout))
			}
		}
	}

	/// Blocking version of `run`. Both pipes are drained at once, so a full pipe can never stall the tool, and a watchdog ends a hung process.
	/// - Parameters:
	///   - path: The absolute path of the executable.
	///   - arguments: Its arguments.
	///   - timeout: Seconds before the process is terminated.
	/// - Returns: The result; status -1 if the tool could not start.
	private static func runNow(_ path: String, _ arguments: [String], timeout: TimeInterval) -> ProcessResult {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: path)
		process.arguments = arguments
		process.standardInput = FileHandle.nullDevice
		let output = Pipe()
		let error = Pipe()
		process.standardOutput = output
		process.standardError = error
		do {
			try process.run()
		} catch {
			return ProcessResult(status: -1, output: "", error: "cannot run \(path): \(error.localizedDescription)")
		}
		// Both pipes are drained at once, so a full pipe can never stall the tool.
		let outData = Box(Data())
		let errData = Box(Data())
		let group = DispatchGroup()
		for (pipe, box) in [(output, outData), (error, errData)] {
			group.enter()
			DispatchQueue.global(qos: .userInitiated).async {
				box.value = pipe.fileHandleForReading.readDataToEndOfFile()
				group.leave()
			}
		}
		let watchdog = DispatchWorkItem {
			if process.isRunning {
				process.terminate()
			}
		}
		DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
		process.waitUntilExit()
		watchdog.cancel()
		group.wait()
		return ProcessResult(status: process.terminationStatus,
			output: String(decoding: outData.value, as: UTF8.self),
			error: String(decoding: errData.value, as: UTF8.self))
	}
}
