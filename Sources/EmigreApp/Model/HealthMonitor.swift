// Role: Collects the daemon status and permission state shown on the Status pane.

import EmigreShared
import FinderSync
import Foundation

enum ExtensionState {
	case unknown, enabled, disabled, notRegistered
}

// Live permission and health checks. Refreshed on launch, when the app becomes
// active, after every lifecycle action and from the Refresh button.
@MainActor
final class HealthMonitor: ObservableObject {
	// From EmigreDaemon itself; nil when it is off or does not answer.
	@Published private(set) var status: DaemonStatus?
	@Published private(set) var statusMissing = false
	@Published private(set) var extensionState: ExtensionState = .unknown
	@Published private(set) var refreshedAt: Date?
	@Published private(set) var refreshing = false

	/// Re-reads the daemon status and the extension state.
	/// - Parameters:
	///   - daemonOn: Whether launchd has the agent loaded; if not, the daemon is not asked.
	///   - control: The connection to ask.
	func refresh(daemonOn: Bool, control: ControlClient) async {
		refreshing = true
		status = daemonOn ? await control.status() : nil
		statusMissing = daemonOn && status == nil
		extensionState = await detectExtension()
		refreshedAt = Date()
		refreshing = false
	}

	/// Takes a status that another caller already fetched, for example while waiting for a save to apply.
	/// - Parameter fresh: The status the daemon just reported.
	func update(_ fresh: DaemonStatus) {
		status = fresh
		statusMissing = false
	}

	/// Asks pluginkit about the Finder extension.
	///
	/// - Returns: Whether the Finder extension is registered and enabled.
	private func detectExtension() async -> ExtensionState {
		let result = await ProcessRunner.run(ProcessRunner.pluginkit, ["-m", "-i", finderExtensionID])
		for line in result.output.split(separator: "\n") where line.contains(finderExtensionID) {
			switch line.trimmingCharacters(in: .whitespaces).first {
			case "+": return .enabled
			case "-": return .disabled
			default: return FIFinderSyncController.isExtensionEnabled ? .enabled : .disabled
			}
		}
		return .notRegistered
	}
}
