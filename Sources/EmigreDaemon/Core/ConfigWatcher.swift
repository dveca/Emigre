// Role: Polls config.json about once a second and hands a changed, valid file to the
//	router. An invalid file is rejected as a whole and the old settings stay.

import EmigreShared
import Foundation

/// Polls the file identity once per second. This covers atomic saves, in-place
/// saves, deletion, recreation and symlinks without a watcher to re-arm.
final class ConfigWatcher {
	private struct Signature: Equatable {
		let values: [Int64]
	}

	private let onChange: (AppConfig) -> Void
	private var last: Signature?
	private var timer: DispatchSourceTimer?
	// What the last read found, for the status shown in Emigre.app.
	private(set) var checkedAt: Date?
	private(set) var loadedAt: Date?
	private(set) var lastError: String?
	private(set) var warnings: [String] = []

	/// Creates the watcher.
	///
	/// - Parameter onChange: Called with each valid configuration, including the first.
	init(onChange: @escaping (AppConfig) -> Void) {
		self.onChange = onChange
	}

	/// Loads the file once and starts the one-second poll.
	func start() {
		// Signature is taken before reading so a save during the read is not lost.
		last = signature()
		load("config loaded")
		let timer = DispatchSource.makeTimerSource(queue: .main)
		timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(500))
		timer.setEventHandler { [weak self] in self?.check() }
		timer.resume()
		self.timer = timer
	}

	/// Fingerprints config.json.
	///
	/// - Returns: A fingerprint of the file (device, inode, size, mtime, ctime), or `nil` if missing.
	private func signature() -> Signature? {
		var info = stat()
		guard stat(configPath, &info) == 0 else { return nil }
		return Signature(values: [
			Int64(info.st_dev), Int64(bitPattern: UInt64(info.st_ino)), Int64(info.st_size),
			Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec),
			Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)])
	}

	/// Reloads when the fingerprint changed; a missing file keeps the old settings.
	private func check() {
		let current = signature()
		if current == last { return }
		last = current
		if current == nil {
			checkedAt = Date()
			lastError = "file is missing; previous settings kept"
			log("warning: config file is missing; keeping previous settings")
			return
		}
		load("config reloaded")
	}

	/// Applies the file if valid. Otherwise the current configuration stays, so
	/// a typo can never stop scroll zoom or the hotkeys.
	/// - Parameter successMessage: The log line to write on success.
	private func load(_ successMessage: String) {
		checkedAt = Date()
		do {
			let result = try loadConfigFile()
			result.warnings.forEach { log("warning: config: \($0)") }
			onChange(result.config)
			loadedAt = checkedAt
			lastError = nil
			warnings = result.warnings
			log("\(successMessage):\n\(result.config.summary)")
		} catch {
			let reason = (error as? ConfigError)?.reason ?? error.localizedDescription
			lastError = reason
			log("warning: config rejected (\(reason)); keeping previous settings")
		}
	}
}
