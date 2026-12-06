import SwiftUI

// Click, then press keys: captures keyCode + modifiers through KeyRecorder.
// Shows the current shortcut, a caption, and any conflict in red.
struct DVShortcutField: View {
	let id: String
	let keyCode: Int
	let modifiers: [String]
	let conflict: String?
	let help: String
	let caption: String
	let onChange: (Int, [String]) -> Void
	@EnvironmentObject private var recorder: KeyRecorder

	private var recording: Bool {
		recorder.activeID == id
	}

	var body: some View {
		DVRowLayout(title: "Shortcut", caption: recording ? (recorder.message ?? caption) : caption, help: help) {
			VStack(alignment: .trailing, spacing: 2) {
				Button {
					if recording {
						recorder.stop()
					} else {
						recorder.start(id: id, onCapture: onChange)
					}
				} label: {
					Text(recording ? "Press keys..." : KeyNames.shortcut(keyCode: keyCode, modifiers: modifiers))
						.font(.system(.body, design: .monospaced))
						.frame(minWidth: 150)
				}
				.buttonStyle(.bordered)
				.tint(recording ? .accentColor : (conflict == nil ? nil : .red))
				.help(help)
				if let conflict = conflict {
					Text(conflict).font(.caption).foregroundStyle(.red)
				}
			}
		}
	}
}
