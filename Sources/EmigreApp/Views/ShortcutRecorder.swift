// Role: A control that records a shortcut by pressing keys.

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
	@Environment(\.theme) private var theme

	/// true while this field is the one being recorded.
	private var recording: Bool {
		recorder.activeID == id
	}

	/// A button showing the shortcut; click, then press the new keys.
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
						.foregroundStyle(recording ? Color.white : theme.primaryText)
						.frame(minWidth: 150)
						.padding(.vertical, 5)
						.padding(.horizontal, 10)
						.background(recording ? theme.accent : theme.window, in: RoundedRectangle(cornerRadius: 6))
						.overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(
							conflict != nil ? theme.danger : (recording ? theme.accent : theme.cardBorder), lineWidth: 1))
						.contentShape(RoundedRectangle(cornerRadius: 6))
				}
				.buttonStyle(.plain)
				.help(help)
				if let conflict = conflict {
					Text(conflict).font(.caption).foregroundStyle(theme.danger)
				}
			}
		}
	}
}
