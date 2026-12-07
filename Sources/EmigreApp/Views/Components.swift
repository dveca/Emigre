// Role: Themed building blocks (DV views) shared by every pane.

import AppKit
import EmigreShared
import SwiftUI

// Every interactive control in Emigre.app is built from the DV wrappers in
// this file (and DVShortcutField in ShortcutRecorder.swift). Each one takes a
// required help: (hover tooltip) and caption: (inline hint) argument, so the
// compiler refuses a control without both. Plain Toggle, Button, Stepper,
// TextField, Picker and ColorPicker are not used anywhere else; Scripts/verify.sh
// checks that. Menu bar items cannot show a caption, so DVMenuCommand takes
// help: only.
//
// Everything draws with the Theme in the environment (Model/Theme.swift).

// Small secondary text under a control's title.
struct Hint: View {
	let text: String
	@Environment(\.theme) private var theme

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(text)
			.font(.caption)
			.foregroundStyle(theme.secondaryText)
			.fixedSize(horizontal: false, vertical: true)
	}
}

// Title and caption on the left, the control on the right.
struct DVRowLayout<Control: View>: View {
	let title: String
	let caption: String
	let help: String
	@ViewBuilder let control: () -> Control
	@Environment(\.theme) private var theme

	var body: some View {
		HStack(alignment: .center, spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				Text(title).foregroundStyle(theme.primaryText)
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
	@Environment(\.theme) private var theme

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
				.tint(theme.accent)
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
	@Environment(\.theme) private var theme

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
					Text(unit).foregroundStyle(theme.secondaryText).frame(width: 24, alignment: .leading)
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
	@Environment(\.theme) private var theme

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
					Text(unit).foregroundStyle(theme.secondaryText).frame(width: 24, alignment: .leading)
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
	@Environment(\.theme) private var theme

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
				Text(title).foregroundStyle(theme.primaryText)
				field
				Hint(caption)
			}
			.help(help)
		}
	}
}

// A color as a well (the macOS color panel) plus its #RRGGBB text. The text
// is committed when it is a valid color; anything else is shown in red.
struct DVColorField: View {
	let title: String
	@Binding var hex: String
	let help: String
	let caption: String
	@Environment(\.theme) private var theme
	@StateObject private var draft = DVColorDraft()

	init(_ title: String, hex: Binding<String>, help: String, caption: String) {
		self.title = title
		self._hex = hex
		self.help = help
		self.caption = caption
	}

	private var color: Binding<Color> {
		Binding(
			get: { Theme.color(hex).map { Color(nsColor: $0) } ?? .clear },
			set: { if let text = $0.hexString { hex = text } })
	}

	var body: some View {
		DVRowLayout(title: title, caption: caption, help: help) {
			HStack(spacing: 8) {
				TextField(title, text: Binding(
					get: { draft.text ?? hex },
					set: { text in
						draft.text = text
						let typed = text.hasPrefix("#") ? text : "#" + text
						if let valid = ThemeConfig.normalizedHex(typed) {
							hex = valid
							draft.text = nil
						}
					}))
					.labelsHidden()
					.textFieldStyle(.roundedBorder)
					.font(.system(.body, design: .monospaced))
					.foregroundStyle(draft.text == nil ? theme.primaryText : theme.danger)
					.frame(width: 100)
					.help(help)
				ColorPicker(title, selection: color, supportsOpacity: false)
					.labelsHidden()
					.help(help)
			}
		}
	}
}

@MainActor
private final class DVColorDraft: ObservableObject {
	// Text being typed that is not a valid color yet.
	@Published var text: String?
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
	@Environment(\.theme) private var theme
	@Environment(\.colorScheme) private var colorScheme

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
		.tint(theme.accent)
		// The menu button draws its label from the SwiftUI scheme, not the
		// window appearance, so a light theme needs it set here too.
		.environment(\.colorScheme, theme.scheme ?? colorScheme)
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

// The look of every DVButton: a themed rounded rectangle.
private struct DVButtonStyle: ButtonStyle {
	enum Kind {
		case normal, prominent, destructive, icon
	}

	let kind: Kind
	let theme: Theme

	func makeBody(configuration: Configuration) -> some View {
		DVButtonBody(configuration: configuration, kind: kind, theme: theme)
	}
}

private struct DVButtonBody: View {
	let configuration: ButtonStyle.Configuration
	let kind: DVButtonStyle.Kind
	let theme: Theme
	@Environment(\.isEnabled) private var isEnabled

	private var foreground: Color {
		switch kind {
		case .prominent: return .white
		case .destructive: return theme.danger
		case .normal: return theme.primaryText
		case .icon: return theme.secondaryText
		}
	}

	private var fill: Color {
		switch kind {
		case .prominent: return theme.accent
		case .normal, .destructive: return theme.card
		case .icon: return .clear
		}
	}

	var body: some View {
		configuration.label
			.font(.callout)
			.foregroundStyle(foreground)
			.padding(.horizontal, kind == .icon ? 4 : 10)
			.padding(.vertical, kind == .icon ? 3 : 5)
			.background(fill, in: RoundedRectangle(cornerRadius: 6))
			.overlay {
				if kind != .icon {
					RoundedRectangle(cornerRadius: 6)
						.strokeBorder(kind == .destructive ? theme.danger.opacity(0.6)
							: kind == .prominent ? theme.accent : theme.cardBorder, lineWidth: 1)
				}
			}
			.brightness(configuration.isPressed ? (kind == .prominent ? -0.08 : 0.06) : 0)
			.opacity(isEnabled ? 1 : 0.45)
			.contentShape(RoundedRectangle(cornerRadius: 6))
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
	@Environment(\.theme) private var theme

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

	private var kind: DVButtonStyle.Kind {
		if iconOnly { return .icon }
		if prominent { return .prominent }
		return role == .destructive ? .destructive : .normal
	}

	var body: some View {
		let button = Button(role: role, action: action) { label }
			.buttonStyle(DVButtonStyle(kind: kind, theme: theme))
			.keyboardShortcut(shortcut)
			.help(help)
		Group {
			switch placement {
			case .below:
				VStack(alignment: .leading, spacing: 3) {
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

// An item in the menu bar. Menus have no room for a caption; the tooltip
// stays required.
struct DVMenuCommand: View {
	let title: String
	let shortcut: KeyboardShortcut?
	let help: String
	let action: () -> Void

	init(_ title: String, shortcut: KeyboardShortcut? = nil, help: String, action: @escaping () -> Void) {
		self.title = title
		self.shortcut = shortcut
		self.help = help
		self.action = action
	}

	var body: some View {
		Button(title, action: action)
			.keyboardShortcut(shortcut)
			.help(help)
	}
}

// A sidebar row: a pill when selected, with its own tooltip and caption.
struct DVSidebarButton: View {
	let title: String
	let systemImage: String
	let selected: Bool
	let shortcut: KeyboardShortcut?
	let help: String
	let caption: String
	let action: () -> Void
	@Environment(\.theme) private var theme

	init(_ title: String, systemImage: String, selected: Bool, shortcut: KeyboardShortcut? = nil,
		help: String, caption: String, action: @escaping () -> Void) {
		self.title = title
		self.systemImage = systemImage
		self.selected = selected
		self.shortcut = shortcut
		self.help = help
		self.caption = caption
		self.action = action
	}

	var body: some View {
		Button(action: action) {
			HStack(spacing: 10) {
				Image(systemName: systemImage)
					.font(.system(size: 15, weight: .medium))
					.foregroundStyle(selected ? Color.white : theme.accent)
					.frame(width: 22)
				VStack(alignment: .leading, spacing: 1) {
					Text(title)
						.fontWeight(selected ? .semibold : .regular)
						.foregroundStyle(selected ? Color.white : theme.primaryText)
					Text(caption)
						.font(.caption)
						.foregroundStyle(selected ? Color.white.opacity(0.8) : theme.secondaryText)
				}
				Spacer(minLength: 0)
			}
			.padding(.horizontal, 10)
			.padding(.vertical, 6)
			.background(selected ? theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8))
			.contentShape(RoundedRectangle(cornerRadius: 8))
		}
		.buttonStyle(.plain)
		.keyboardShortcut(shortcut)
		.help(help)
		.accessibilityAddTraits(selected ? .isSelected : [])
	}
}

// A one pixel line in the theme's border color.
struct DVDivider: View {
	@Environment(\.theme) private var theme

	var body: some View {
		Rectangle().fill(theme.cardBorder).frame(height: 1)
	}
}

// A titled group of rows on a card, with an optional note under it.
struct DVSection<Content: View>: View {
	let title: String?
	let footer: String?
	@ViewBuilder let content: () -> Content
	@Environment(\.theme) private var theme

	init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
		self.title = title
		self.footer = footer
		self.content = content
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			if let title = title {
				Text(title.uppercased())
					.font(.caption.weight(.semibold))
					.tracking(0.6)
					.foregroundStyle(theme.secondaryText)
					.padding(.leading, 4)
			}
			VStack(alignment: .leading, spacing: 12) {
				content()
			}
			.padding(14)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(theme.card, in: RoundedRectangle(cornerRadius: 10))
			.overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.cardBorder, lineWidth: 1))
			if let footer = footer {
				Hint(footer).padding(.leading, 4)
			}
		}
	}
}

// A label and a read-only value on one row.
struct DVInfoRow: View {
	let label: String
	let value: String
	@Environment(\.theme) private var theme

	init(_ label: String, _ value: String) {
		self.label = label
		self.value = value
	}

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: 12) {
			Text(label).foregroundStyle(theme.primaryText)
			Spacer(minLength: 8)
			Text(value)
				.foregroundStyle(theme.secondaryText)
				.multilineTextAlignment(.trailing)
				.textSelection(.enabled)
		}
	}
}

private struct PaneEnabledKey: EnvironmentKey {
	static let defaultValue = true
}

extension EnvironmentValues {
	// False while a pane's own switch is off: its settings are shown dimmed.
	var paneEnabled: Bool {
		get { self[PaneEnabledKey.self] }
		set { self[PaneEnabledKey.self] = newValue }
	}
}

// The scrolling body of a pane. Sections stack in a column of readable width.
struct PaneScroll<Content: View>: View {
	@ViewBuilder let content: () -> Content
	@Environment(\.paneEnabled) private var enabled

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				content()
			}
			.disabled(!enabled)
			.opacity(enabled ? 1 : 0.45)
			.padding(.horizontal, 24)
			.padding(.vertical, 20)
			.frame(maxWidth: 860)
			.frame(maxWidth: .infinity)
		}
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

	func color(_ theme: Theme) -> Color {
		switch self {
		case .ok: return theme.success
		case .warning: return theme.warning
		case .bad: return theme.danger
		case .unknown: return theme.secondaryText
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
	@Environment(\.theme) private var theme

	var body: some View {
		Image(systemName: badge.symbol)
			.foregroundStyle(badge.color(theme))
			.font(.title3)
			.frame(width: 24)
			.accessibilityLabel(badge.word)
	}
}

// A small colored word, for example OK next to a permission.
struct BadgeWord: View {
	let badge: Badge
	@Environment(\.theme) private var theme

	var body: some View {
		Text(badge.word)
			.font(.caption2.weight(.bold))
			.foregroundStyle(badge.color(theme))
			.padding(.horizontal, 6)
			.padding(.vertical, 1)
			.background(badge.color(theme).opacity(0.16), in: Capsule())
	}
}

// A colored banner for errors, warnings and notes.
struct Banner<Actions: View>: View {
	let badge: Badge
	let title: String
	let detail: String
	@ViewBuilder let actions: () -> Actions
	@Environment(\.theme) private var theme

	var body: some View {
		HStack(alignment: .top, spacing: 10) {
			BadgeView(badge: badge)
			VStack(alignment: .leading, spacing: 4) {
				Text(title).fontWeight(.semibold).foregroundStyle(theme.primaryText)
				if !detail.isEmpty {
					Text(detail)
						.font(.callout)
						.foregroundStyle(theme.primaryText)
						.fixedSize(horizontal: false, vertical: true)
						.textSelection(.enabled)
				}
				HStack(spacing: 8) {
					actions()
				}
			}
			Spacer(minLength: 0)
		}
		.padding(10)
		.background(badge.color(theme).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
		.overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(badge.color(theme).opacity(0.35), lineWidth: 1))
	}
}

extension Banner where Actions == EmptyView {
	init(badge: Badge, title: String, detail: String) {
		self.init(badge: badge, title: title, detail: detail) { EmptyView() }
	}
}
