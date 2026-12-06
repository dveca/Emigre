import AppKit
import DVDaemonShared
import SwiftUI

struct DiagnosticsView: View {
	@EnvironmentObject private var health: HealthMonitor
	// View state in an ObservableObject: @State is a macro that the Command Line
	// Tools cannot expand.
	@StateObject private var state = DiagnosticsViewState()

	private static let extensionLogCommand =
		"/usr/bin/log show --last 10m --predicate 'subsystem == \"com.dveca.dvdaemon\"'"

	var body: some View {
		Form {
			Section("Logs") {
				HStack(spacing: 12) {
					DVButton("Open Output Log", systemImage: "doc.plaintext",
						help: "Opens \(daemonOutLogPath) in Console. dvdaemon writes standard output here.",
						caption: daemonOutLogPath) {
						openLog(daemonOutLogPath)
					}
					DVButton("Open Error Log", systemImage: "exclamationmark.bubble",
						help: "Opens \(daemonErrLogPath) in Console. dvdaemon logs config reloads, warnings and tap recovery here.",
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
			Section("Configuration") {
				HStack(spacing: 12) {
					DVButton("Open config.json", systemImage: "curlybraces",
						help: "Opens \(configPath) in your default editor for JSON files. Unsaved changes in this app are not in the file yet.",
						caption: "Edit by hand") {
						NSWorkspace.shared.open(URL(fileURLWithPath: configPath))
					}
					DVButton("Reveal Config Folder", systemImage: "folder",
						help: "Shows ~/.config/dvdaemon (config.json and templates) in Finder.",
						caption: "~/.config/dvdaemon") {
						NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: configPath)])
					}
				}
				DVButton("Run Check Config", systemImage: "checkmark.seal",
					help: "Runs dvdaemon --check-config on the saved file and shows whether it is valid and the effective settings.",
					caption: "dvdaemon --check-config") {
					runCheck()
				}
				.disabled(state.running || !FileManager.default.isExecutableFile(atPath: daemonBinaryPath))
				if let output = state.checkOutput {
					ScrollView {
						Text(output)
							.font(.system(.caption, design: .monospaced))
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
					.frame(minHeight: 80, maxHeight: 220)
					.padding(8)
					.background((state.checkFailed ? Color.red : Color.secondary).opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
				}
				if let warnings = health.status?.configWarnings, !warnings.isEmpty {
					Banner(badge: .warning, title: "Warnings from the running dvdaemon",
						detail: warnings.joined(separator: "\n"))
				}
			}
			Section("Finder") {
				DVButton("Relaunch Finder", systemImage: "arrow.clockwise.circle",
					help: "Quits Finder; macOS starts it again at once. Helps when the context menu does not appear after an install.",
					caption: "killall Finder") {
					Task {
						_ = await ProcessRunner.run("/usr/bin/killall", ["Finder"])
					}
				}
			}
			Section("Versions") {
				LabeledContent("DVDaemon.app") {
					Text(dvdaemonVersion)
				}
				LabeledContent("dvdaemon") {
					Text(health.status?.version ?? "not reported")
				}
				LabeledContent("App location") {
					Text(Bundle.main.bundlePath).textSelection(.enabled)
				}
			}
			if let message = state.message {
				Section {
					Hint(message)
				}
			}
		}
		.formStyle(.grouped)
	}

	private func openLog(_ path: String) {
		guard FileManager.default.fileExists(atPath: path) else {
			state.message = "\(path) does not exist yet. It is created when dvdaemon first runs."
			return
		}
		let console = URL(fileURLWithPath: "/System/Applications/Utilities/Console.app")
		NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: console,
			configuration: NSWorkspace.OpenConfiguration())
		state.message = nil
	}

	private func runCheck() {
		state.running = true
		Task {
			let result = await ProcessRunner.run(daemonBinaryPath, ["--check-config"])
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
