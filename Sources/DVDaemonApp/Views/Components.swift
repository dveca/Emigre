import AppKit
import SwiftUI

// Every interactive control in DVDaemon.app is built from the DV wrappers in
// this file (and DVShortcutField in ShortcutRecorder.swift). Each one takes a
// required help: (hover tooltip) and caption: (inline hint) argument, so the
// compiler refuses a control without both. Plain Toggle, Button, Stepper,
// TextField and Picker are not used anywhere else; Scripts/verify.sh checks that.

// Small secondary text under a control's title.
struct Hint: View {
	let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(text)
			.font(.caption)
			.foregroundStyle(.secondary)
			.fixedSize(horizontal: false, vertical: true)
	}
}

// Title and caption on the left, the control on the right.
struct DVRowLayout<Control: View>: View {
	let title: String
	let caption: String
	let help: String
	@ViewBuilder let control: () -> Control

	var body: some View {
		HStack(alignment: .center, spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
				Hint(caption)
			}
			Spacer(minLength: 8)
			control()
		}
		.help(help)
	}
}

struct DVToggle: View {
	let title: String
	@Binding var isOn: Bool
	let help: String
	let caption: String

	init(_ title: String, isOn: Binding<Bool>, help: String, caption: String) {
		self.title = title
		self._isOn = isOn
		self.help = help
		self.caption = caption
	}

	var body: some View {
		DVRowLayout(title: title, caption: caption, help: help) {
			Toggle(title, isOn: $isOn)
				.labelsHidden()
				.toggleStyle(.switch)
				.controlSize(.small)
				.help(help)
		}
	}
}

// A whole number with a text field and a stepper; values are clamped to range.
struct DVIntStepper: View {
	let title: String
	@Binding var value: Int
	let range: ClosedRange<Int>
	let step: Int
	let unit: String
	let help: String
	let caption: String

	init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, unit: String = "",
		help: String, caption: String) {
		self.title = title
		self._value = value
		self.range = range
		self.step = step
		self.unit = unit
		self.help = help
		self.caption = caption
	}

	var body: some View {
		DVRowLayout(title: title, caption: caption, help: help) {
			HStack(spacing: 4) {
				TextField(title, value: $value, format: .number.grouping(.never))
					.labelsHidden()
					.multilineTextAlignment(.trailing)
					.frame(width: 64)
				Stepper(title, value: $value, in: range, step: step)
					.labelsHidden()
				if !unit.isEmpty {
					Text(unit).foregroundStyle(.secondary).frame(width: 24, alignment: .leading)
				}
			}
			.help(help)
		}
	}
}

struct DVDoubleStepper: View {
	let title: String
	@Binding var value: Double
	let range: ClosedRange<Double>
	let step: Double
	let unit: String
	let help: String
	let caption: String

	init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 1, unit: String = "",
		help: String, caption: String) {
		self.title = title
		self._value = value
		self.range = range
		self.step = step
		self.unit = unit
		self.help = help
		self.caption = caption
	}

	var body: some View {
		DVRowLayout(title: title, caption: caption, help: help) {
			HStack(spacing: 4) {
				TextField(title, value: $value, format: .number.precision(.fractionLength(0...2)).grouping(.never))
					.labelsHidden()
					.multilineTextAlignment(.trailing)
					.frame(width: 64)
				Stepper(title, value: $value, in: range, step: step)
					.labelsHidden()
				if !unit.isEmpty {
					Text(unit).foregroundStyle(.secondary).frame(width: 24, alignment: .leading)
				}
			}
			.help(help)
		}
	}
}

struct DVTextField: View {
	enum Layout {
		// Title and caption left, field right.
		case inline
		// Title, then a full width field, then the caption.
		case stacked
	}

	let title: String
	@Binding var text: String
	let prompt: String
	let layout: Layout
	let monospaced: Bool
	let help: String
	let caption: String

	init(_ title: String, text: Binding<String>, prompt: String = "", layout: Layout = .inline,
		monospaced: Bool = false, help: String, caption: String) {
		self.title = title
		self._text = text
		self.prompt = prompt
		self.layout = layout
		self.monospaced = monospaced
		self.help = help
		self.caption = caption
	}

	private var field: some View {
		TextField(title, text: $text, prompt: Text(prompt))
			.labelsHidden()
			.textFieldStyle(.roundedBorder)
			.font(monospaced ? .system(.body, design: .monospaced) : .body)
			.autocorrectionDisabled()
			.help(help)
	}

	var body: some View {
		switch layout {
		case .inline:
			DVRowLayout(title: title, caption: caption, help: help) {
				field.frame(minWidth: 180, maxWidth: 260)
			}
		case .stacked:
			VStack(alignment: .leading, spacing: 4) {
				Text(title)
				field
				Hint(caption)
			}
			.help(help)
		}
	}
}

struct DVPickerOption<Value: Hashable>: Identifiable {
	let value: Value
	let title: String
	var id: Value { value }
}

struct DVPicker<Value: Hashable>: View {
	let title: String
	@Binding var selection: Value
	let options: [DVPickerOption<Value>]
	let segmented: Bool
	let help: String
	let caption: String

	init(_ title: String, selection: Binding<Value>, options: [DVPickerOption<Value>], segmented: Bool = false,
		help: String, caption: String) {
		self.title = title
		self._selection = selection
		self.options = options
		self.segmented = segmented
		self.help = help
		self.caption = caption
	}

	@ViewBuilder
	private var picker: some View {
		let base = Picker(title, selection: $selection) {
			ForEach(options) { option in
				Text(option.title).tag(option.value)
			}
		}
		.labelsHidden()
		.help(help)
		if segmented {
			base.pickerStyle(.segmented).fixedSize()
		} else {
			base.pickerStyle(.menu).frame(maxWidth: 260)
		}
	}

	var body: some View {
		DVRowLayout(title: title, caption: caption, help: help) {
			picker
		}
	}
}

struct DVButton: View {
	enum CaptionPlacement {
		case below, trailing
	}

	let title: String
	let systemImage: String?
	let role: ButtonRole?
	let prominent: Bool
	let iconOnly: Bool
	let placement: CaptionPlacement
	let shortcut: KeyboardShortcut?
	let help: String
	let caption: String
	let action: () -> Void

	init(_ title: String, systemImage: String? = nil, role: ButtonRole? = nil, prominent: Bool = false,
		iconOnly: Bool = false, placement: CaptionPlacement = .below, shortcut: KeyboardShortcut? = nil,
		help: String, caption: String, action: @escaping () -> Void) {
		self.title = title
		self.systemImage = systemImage
		self.role = role
		self.prominent = prominent
		self.iconOnly = iconOnly
		self.placement = placement
		self.shortcut = shortcut
		self.help = help
		self.caption = caption
		self.action = action
	}

	@ViewBuilder
	private var label: some View {
		if let systemImage = systemImage {
			if iconOnly {
				Image(systemName: systemImage).accessibilityLabel(title)
			} else {
				Label(title, systemImage: systemImage)
			}
		} else {
			Text(title)
		}
	}

	@ViewBuilder
	private var button: some View {
		let base = Button(role: role, action: action) { label }
			.keyboardShortcut(shortcut)
			.help(help)
		if prominent {
			base.buttonStyle(.borderedProminent)
		} else if iconOnly {
			base.buttonStyle(.borderless)
		} else {
			base.buttonStyle(.bordered)
		}
	}

	var body: some View {
		Group {
			switch placement {
			case .below:
				VStack(alignment: .leading, spacing: 2) {
					button
					Hint(caption)
				}
			case .trailing:
				HStack(spacing: 4) {
					button
					Hint(caption)
				}
			}
		}
		.help(help)
	}
}

// A sidebar row. The List around it is the control; each row carries its own
// tooltip and caption.
struct DVSidebarItem: View {
	let title: String
	let systemImage: String
	let help: String
	let caption: String

	init(_ title: String, systemImage: String, help: String, caption: String) {
		self.title = title
		self.systemImage = systemImage
		self.help = help
		self.caption = caption
	}

	var body: some View {
		Label {
			VStack(alignment: .leading, spacing: 1) {
				Text(title)
				Hint(caption)
			}
		} icon: {
			Image(systemName: systemImage)
		}
		.padding(.vertical, 2)
		.help(help)
	}
}

// A colored status symbol.
enum Badge {
	case ok, warning, bad, unknown

	var symbol: String {
		switch self {
		case .ok: return "checkmark.circle.fill"
		case .warning: return "exclamationmark.triangle.fill"
		case .bad: return "xmark.octagon.fill"
		case .unknown: return "questionmark.circle"
		}
	}

	var color: Color {
		switch self {
		case .ok: return .green
		case .warning: return .orange
		case .bad: return .red
		case .unknown: return .secondary
		}
	}

	var word: String {
		switch self {
		case .ok: return "OK"
		case .warning: return "Check"
		case .bad: return "Problem"
		case .unknown: return "Unknown"
		}
	}
}

struct BadgeView: View {
	let badge: Badge

	var body: some View {
		Image(systemName: badge.symbol)
			.foregroundStyle(badge.color)
			.font(.title3)
			.frame(width: 24)
			.accessibilityLabel(badge.word)
	}
}

// A colored banner for errors, warnings and notes.
struct Banner<Actions: View>: View {
	let badge: Badge
	let title: String
	let detail: String
	@ViewBuilder let actions: () -> Actions

	var body: some View {
		HStack(alignment: .top, spacing: 10) {
			BadgeView(badge: badge)
			VStack(alignment: .leading, spacing: 4) {
				Text(title).fontWeight(.semibold)
				if !detail.isEmpty {
					Text(detail).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
				}
				HStack(spacing: 8) {
					actions()
				}
			}
			Spacer(minLength: 0)
		}
		.padding(10)
		.background(badge.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
	}
}

extension Banner where Actions == EmptyView {
	init(badge: Badge, title: String, detail: String) {
		self.init(badge: badge, title: title, detail: detail) { EmptyView() }
	}
}
