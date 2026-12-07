// Role: The Diagnostics pane: logs, config file and config check.

import AppKit
import EmigreShared
import SwiftUI

struct DiagnosticsView: View {
	@EnvironmentObject private var health: HealthMonitor
	// View state in an ObservableObject: @State is a macro that the Command Line
	// Tools cannot expand.
	@StateObject private var state = DiagnosticsViewState()
	@Environment(\.theme) private var theme

	private static let extensionLogCommand =
		"/usr/bin/log show --last 10m --predicate 'subsystem == \"com.donveca.Emigre\"'"

	/// The log and config tools: open the logs, open the config, run the config check.
	var body: some View {
		PaneScroll {
			DVSection("Logs") {
				HStack(spacing: 12) {
					DVButton("Open Output Log", systemImage: "doc.plaintext",
						help: "Opens \(daemonOutLogPath) in Console. EmigreDaemon writes standard output here.",
						caption: daemonOutLogPath) {
						openLog(daemonOutLogPath)
					}
					DVButton("Open Error Log", systemImage: "exclamationmark.bubble",
						help: "Opens \(daemonErrLogPath) in Console. EmigreDaemon logs config reloads, warnings and tap recovery here.",
						caption: daemonErrLogPath) {
						openLog(daemonErrLogPath)
					}
				}
				DVButton("Copy Extension Log Command", systemImage: "doc.on.doc",
					help: "Copies a Terminal command that shows the Finder extension's log from the last 10 minutes.",
					caption: "Paste into Terminal") {
					NSPasteboard.general.clearContents()
					NSPasteboard.general.setString(Self.extensionLogCommand, forType: .string)
					state.message = "Copied: \(Self.extensionLogCommand)"
				}
			}
			DVSection("Configuration") {
				HStack(spacing: 12) {
					DVButton("Open config.json", systemImage: "curlybraces",
						help: "Opens \(configPath) in your default editor for JSON files. Unsaved changes in this app are not in the file yet.",
						caption: "Edit by hand") {
						NSWorkspace.shared.open(URL(fileURLWithPath: configPath))
					}
					DVButton("Reveal Config Folder", systemImage: "folder",
						help: "Shows ~/.config/emigre (config.json and templates) in Finder.",
						caption: "~/.config/emigre") {
						NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: configPath)])
					}
				}
				DVButton("Run Check Config", systemImage: "checkmark.seal",
					help: "Runs EmigreDaemon --check-config on the saved file and shows whether it is valid and the effective settings.",
					caption: "EmigreDaemon --check-config") {
					runCheck()
				}
				.disabled(state.running || !FileManager.default.isExecutableFile(atPath: activeDaemonPath()))
				if let output = state.checkOutput {
					ScrollView {
						Text(output)
							.font(.system(.caption, design: .monospaced))
							.foregroundStyle(theme.primaryText)
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
					.frame(minHeight: 80, maxHeight: 220)
					.padding(8)
					.background(theme.window, in: RoundedRectangle(cornerRadius: 6))
					.overlay(RoundedRectangle(cornerRadius: 6)
						.strokeBorder(state.checkFailed ? theme.danger : theme.cardBorder, lineWidth: 1))
				}
				if let warnings = health.status?.configWarnings, !warnings.isEmpty {
					Banner(badge: .warning, title: "Warnings from the running EmigreDaemon",
						detail: warnings.joined(separator: "\n"))
				}
			}
			DVSection("Finder") {
				DVButton("Relaunch Finder", systemImage: "arrow.clockwise.circle",
					help: "Quits Finder; macOS starts it again at once. Helps when the context menu does not appear after an install.",
					caption: "killall Finder") {
					Task {
						_ = await ProcessRunner.run("/usr/bin/killall", ["Finder"])
					}
				}
			}
			DVSection("Versions") {
				DVInfoRow("Emigre.app", emigreVersion)
				DVInfoRow("EmigreDaemon", health.status?.version ?? "not reported")
				DVInfoRow("App location", Bundle.main.bundlePath)
			}
			if let message = state.message {
				Hint(message)
			}
		}
	}

	/// Opens a log file in Console.
	/// - Parameter path: The log file; a message is shown if it does not exist yet.
	private func openLog(_ path: String) {
		guard FileManager.default.fileExists(atPath: path) else {
			state.message = "\(path) does not exist yet. It is created when EmigreDaemon first runs."
			return
		}
		let console = URL(fileURLWithPath: "/System/Applications/Utilities/Console.app")
		NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: console,
			configuration: NSWorkspace.OpenConfiguration())
		state.message = nil
	}

	/// Runs the daemon's --check-config and shows its output.
	private func runCheck() {
		state.running = true
		Task {
			let result = await ProcessRunner.run(activeDaemonPath(), ["--check-config"])
			state.checkOutput = result.text.isEmpty ? "(no output)" : result.text
			state.checkFailed = !result.ok
			state.running = false
		}
	}
}

@MainActor
private final class DiagnosticsViewState: ObservableObject {
	@Published var checkOutput: String?
	@Published var checkFailed = false
	@Published var running = false
	@Published var message: String?
}
