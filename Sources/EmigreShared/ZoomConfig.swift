// Role: The zoom section of config.json: parsing and validation.

import Foundation

// The "zoom" section of config.json. Shared so that Emigre.app validates a file
// with exactly the rules the daemon applies.
public struct ZoomConfig {
	public var enabled = true
	// Points of continuous (trackpad style) scrolling needed for one zoom step.
	public var pointsPerStep = 12.0
	// Minimum gap between emitted steps.
	public var debounceMs = 50
	// Idle time after which a partial accumulation is discarded.
	public var idleResetMs = 200
	// Key pairs sent per notch of a notched wheel.
	public var stepsPerNotch = 1
	public var directionMode = "physical"
	public var invertDirection = false
	// Apps that receive Control+scroll untouched. REAPER has its own bindings.
	public var excludedBundleIDs: Set<String> = ["com.cockos.reaper"]

	public static let pointsPerStepRange = 1.0...500.0
	public static let debounceMsRange = 10...1000
	public static let idleResetMsRange = 50...5000
	public static let stepsPerNotchRange = 1...5
	public static let directionModes = ["physical", "system"]
	public static let defaultExcludedBundleIDs = ["com.cockos.reaper"]

	/// Creates a configuration with the default zoom settings.
	public init() {}

	// Ordered, as written to a new config file.
	public static let fileDefaults: [(String, Any)] = [
		("enabled", true), ("pointsPerStep", 12), ("debounceMs", 50), ("idleResetMs", 200),
		("stepsPerNotch", 1), ("directionMode", "physical"), ("invertDirection", false),
		("excludedBundleIDs", defaultExcludedBundleIDs)
	]

	/// One line with every setting, for the daemon log.
	public var summary: String {
		let excluded = excludedBundleIDs.sorted().joined(separator: ", ")
		return "enabled=\(enabled) pointsPerStep=\(pointsPerStep) debounceMs=\(debounceMs)"
			+ " idleResetMs=\(idleResetMs) stepsPerNotch=\(stepsPerNotch)"
			+ " directionMode=\(directionMode) invertDirection=\(invertDirection)"
			+ " excludedBundleIDs=[\(excluded)]"
	}

	// Every field is optional so that a missing (or null) key means "use the default".
	private struct Raw: Decodable {
		var enabled: Bool?
		var pointsPerStep: Double?
		var debounceMs: Int?
		var idleResetMs: Int?
		var stepsPerNotch: Int?
		var directionMode: String?
		var invertDirection: Bool?
		var excludedBundleIDs: [String]?
	}

	/// Validates the zoom section. Every key is optional; a value outside its range
	/// rejects the whole file rather than being clamped.
	/// - Parameters:
	///   - object: The section's JSON object.
	///   - warnings: Receives non-fatal messages.
	/// - Returns: The configuration.
	/// - Throws: ConfigError for a wrong type or an out-of-range value.
	public static func parse(_ object: [String: Any], _ warnings: inout [String]) throws -> ZoomConfig {
		warnUnknownKeys(object, known: Set(fileDefaults.map { $0.0 }), in: "zoom.", &warnings)
		for key in ["debounceMs", "idleResetMs", "stepsPerNotch"] {
			if let number = object[key] as? NSNumber, number.doubleValue != number.doubleValue.rounded() {
				throw ConfigError(reason: "\(key) must be a whole number")
			}
		}
		let raw = try decodeSection(Raw.self, object, "zoom")
		var config = ZoomConfig()
		if let value = raw.enabled {
			config.enabled = value
		}
		if let value = raw.pointsPerStep {
			guard pointsPerStepRange.contains(value) else {
				throw ConfigError(reason: "pointsPerStep must be 1 to 500")
			}
			config.pointsPerStep = value
		}
		if let value = raw.debounceMs {
			guard debounceMsRange.contains(value) else {
				throw ConfigError(reason: "debounceMs must be 10 to 1000")
			}
			config.debounceMs = value
		}
		if let value = raw.idleResetMs {
			guard idleResetMsRange.contains(value) else {
				throw ConfigError(reason: "idleResetMs must be 50 to 5000")
			}
			config.idleResetMs = value
		}
		if let value = raw.stepsPerNotch {
			guard stepsPerNotchRange.contains(value) else {
				throw ConfigError(reason: "stepsPerNotch must be 1 to 5")
			}
			config.stepsPerNotch = value
		}
		if let value = raw.directionMode {
			guard directionModes.contains(value) else {
				throw ConfigError(reason: "directionMode must be \"physical\" or \"system\"")
			}
			config.directionMode = value
		}
		if let value = raw.invertDirection {
			config.invertDirection = value
		}
		if let value = raw.excludedBundleIDs {
			guard value.count <= 100, !value.contains(where: { $0.isEmpty }) else {
				throw ConfigError(reason: "excludedBundleIDs must hold 0 to 100 non-empty strings")
			}
			config.excludedBundleIDs = Set(value)
			if value.isEmpty {
				warnings.append("excludedBundleIDs is empty, so no app is excluded")
			}
		}
		return config
	}
}
