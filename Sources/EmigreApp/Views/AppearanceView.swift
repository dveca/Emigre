// Role: The Appearance pane: theme preset picker, preset cards and color fields.

import EmigreShared
import SwiftUI

// The "theme" section of config.json: a preset plus nine colors.
struct AppearanceView: View {
	@EnvironmentObject private var config: ConfigDocument
	@Environment(\.theme) private var theme

	private static let tokenInfo: [String: (title: String, caption: String)] = [
		"windowBackground": ("Window background", "The canvas behind the cards"),
		"sidebarBackground": ("Sidebar background", "Sidebar, status strip and save bar"),
		"cardBackground": ("Card background", "Groups of settings and buttons"),
		"cardBorder": ("Card border", "Outlines and dividers"),
		"primaryText": ("Primary text", "Titles and values"),
		"secondaryText": ("Secondary text", "Captions like this one"),
		"accentColor": ("Accent", "Selection, switches, prominent buttons"),
		"successColor": ("Success", "OK badges"),
		"warningColor": ("Warning", "Check badges and unsaved changes")
	]

	/// The preset choices for the picker; System is spelled out because its colors follow macOS.
	private var presetOptions: [DVPickerOption<String>] {
		ThemeConfig.presetNames.map { name in
			DVPickerOption(value: name, title: name == ThemeConfig.systemPreset
				? "System (follows macOS Light/Dark)" : name)
		}
	}

	/// The Theme section (preset picker and cards) and the Colors section.
	var body: some View {
		PaneScroll {
			DVSection("Theme", footer: "Changes show at once; Save writes them to config.json under \"theme\". EmigreDaemon ignores this section.") {
				DVPicker("Preset", selection: Binding(get: { config.themePreset }, set: { config.selectThemePreset($0) }),
					options: presetOptions,
					help: "Chooses a color theme. A named preset writes all nine colors into config.json so each can be changed; System writes only the name and follows the macOS appearance.",
					caption: config.customizedThemeKeys.isEmpty ? "Default: \(ThemeConfig.defaultPreset)"
						: "\(config.customizedThemeKeys.count) color(s) changed from the preset")
				PresetStrip(selected: config.themePreset) { name in
					config.selectThemePreset(name)
				}
				if !config.customizedThemeKeys.isEmpty {
					DVButton("Reset Colors to Preset", systemImage: "arrow.uturn.backward",
						help: "Puts every color back to the values of \(config.themePreset).",
						caption: "Undo color changes") {
						config.selectThemePreset(config.themePreset)
					}
				}
			}
			DVSection("Colors", footer: "Hex as #RRGGBB (or #RRGGBBAA). Click a well to use the macOS color panel. A color that is not written in the file comes from the preset.") {
				ForEach(ThemeConfig.tokenKeys, id: \.self) { key in
					let info = Self.tokenInfo[key]!
					DVColorField(info.title, hex: config.themeHexBinding(key),
						help: "\(info.caption). Saved as theme.\(key).",
						caption: info.caption + (config.customizedThemeKeys.contains(key) ? " - changed" : ""))
				}
			}
		}
	}
}

// One swatch per preset. Each is a DVButton, so it has a tooltip and caption.
private struct PresetStrip: View {
	let selected: String
	let choose: (String) -> Void
	@Environment(\.theme) private var theme

	/// The row of preset cards, each a swatch with a button.
	var body: some View {
		HStack(alignment: .top, spacing: 12) {
			ForEach(ThemeConfig.presetNames, id: \.self) { name in
				VStack(alignment: .leading, spacing: 6) {
					swatch(name)
						.overlay(RoundedRectangle(cornerRadius: 8)
							.strokeBorder(name == selected ? theme.accent : theme.cardBorder,
								lineWidth: name == selected ? 2 : 1))
					DVButton(name == ThemeConfig.systemPreset ? "System" : name,
						help: "Switches to the \(name) theme.",
						caption: name == selected ? "In use" : "Click to use") {
						choose(name)
					}
				}
			}
		}
	}

	/// Draws a small mock window in a preset's colors.
	/// - Parameter name: A preset name.
	/// - Returns: The swatch; System is drawn half light and half dark.
	@ViewBuilder
	private func swatch(_ name: String) -> some View {
		let tokens = ThemeConfig.presetTokens(name)
		if tokens.isEmpty {
			// System: half light, half dark.
			HStack(spacing: 0) {
				Color(nsColor: Theme.color("#F5F5F7")!)
				Color(nsColor: Theme.color("#1E1E1E")!)
			}
			.frame(width: 96, height: 56)
			.clipShape(RoundedRectangle(cornerRadius: 8))
		} else {
			let color = { (key: String) in Color(nsColor: Theme.color(tokens[key]!)!) }
			ZStack(alignment: .topLeading) {
				color("windowBackground")
				HStack(spacing: 0) {
					color("sidebarBackground").frame(width: 22)
					VStack(alignment: .leading, spacing: 4) {
						RoundedRectangle(cornerRadius: 3).fill(color("cardBackground"))
							.overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(color("cardBorder"), lineWidth: 1))
							.frame(height: 24)
						HStack(spacing: 4) {
							Capsule().fill(color("accentColor")).frame(width: 22, height: 6)
							Circle().fill(color("successColor")).frame(width: 6, height: 6)
							Circle().fill(color("warningColor")).frame(width: 6, height: 6)
						}
					}
					.padding(6)
				}
			}
			.frame(width: 96, height: 56)
			.clipShape(RoundedRectangle(cornerRadius: 8))
		}
	}
}
