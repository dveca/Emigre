import DVDaemonShared
import Foundation

// Polls the file identity once per second. This covers atomic saves, in-place
// saves, deletion, recreation and symlinks without a watcher to re-arm.
final class ConfigWatcher {
	private struct Signature: Equatable {
		let values: [Int64]
	}

	private let onChange: (AppConfig) -> Void
	private var last: Signature?
	private var timer: DispatchSourceTimer?
	// What the last read found, for the status shown in DVDaemon.app.
	private(set) var checkedAt: Date?
	private(set) var loadedAt: Date?
	private(set) var lastError: String?
	private(set) var warnings: [String] = []

	init(onChange: @escaping (AppConfig) -> Void) {
		self.onChange = onChange
	}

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

	private func signature() -> Signature? {
		var info = stat()
		guard stat(configPath, &info) == 0 else { return nil }
		return Signature(values: [
			Int64(info.st_dev), Int64(bitPattern: UInt64(info.st_ino)), Int64(info.st_size),
			Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec),
			Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)])
	}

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

	// Applies the file if valid. Otherwise the current configuration stays.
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
