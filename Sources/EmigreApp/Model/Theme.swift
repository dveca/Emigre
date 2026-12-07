// Role: Resolves the theme section of config.json into the colors the views draw with.

import AppKit
import EmigreShared
import SwiftUI

/// Every color the views draw with, plus the light or dark scheme the system
/// controls must use to stay readable on the theme's canvas.
struct Theme: Equatable {
	var window: Color
	var sidebar: Color
	var card: Color
	var cardBorder: Color
	var primaryText: Color
	var secondaryText: Color
	var accent: Color
	var success: Color
	var warning: Color
	var danger: Color
	// Nil follows macOS. Set for the hex themes, so system controls (text
	// fields, menus, alerts) match the canvas.
	var scheme: ColorScheme?
	// For the window and titlebar, which are AppKit.
	var windowNSColor: NSColor

	/// Converts hex text to a color.
	///
	/// - Parameter hex: "#RRGGBB" or "#RRGGBBAA".
	/// - Returns: The color, or `nil` if the text is not valid hex.
	static func color(_ hex: String) -> NSColor? {
		guard let parts = ThemeConfig.components(hex) else { return nil }
		return NSColor(srgbRed: parts.red, green: parts.green, blue: parts.blue, alpha: parts.alpha)
	}

	/// Perceived lightness from 0 (black) to 1 (white).
	/// - Parameter color: Any color.
	/// - Returns: The luminance, or 0 if the color cannot be converted to sRGB.
	static func luminance(_ color: NSColor) -> Double {
		guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
		return 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
	}

	/// Resolves a theme. The scheme comes from the canvas luminance: a light
	/// canvas needs the light scheme or menus draw white text on white.
	/// - Parameter config: The theme section of the document being edited.
	init(_ config: ThemeConfig) {
		/// Looks up one color for the theme.
		///
		/// - Parameter key: A color token.
		/// - Returns: The theme's color, or the system color when the theme gives none.
		func resolve(_ key: String) -> NSColor {
			config.value(key).flatMap(Theme.color) ?? Theme.systemColors[key]!
		}
		let window = resolve("windowBackground")
		windowNSColor = Theme.opaque(window)
		self.window = Color(nsColor: window)
		sidebar = Color(nsColor: resolve("sidebarBackground"))
		card = Color(nsColor: resolve("cardBackground"))
		cardBorder = Color(nsColor: resolve("cardBorder"))
		primaryText = Color(nsColor: resolve("primaryText"))
		secondaryText = Color(nsColor: resolve("secondaryText"))
		accent = Color(nsColor: resolve("accentColor"))
		success = Color(nsColor: resolve("successColor"))
		warning = Color(nsColor: resolve("warningColor"))
		if config.value("windowBackground") == nil {
			scheme = nil
			danger = Color(nsColor: .systemRed)
		} else {
			let dark = Theme.luminance(window) < 0.5
			scheme = dark ? .dark : .light
			danger = dark ? Color(nsColor: Theme.color("#F14C4C")!) : Color(nsColor: Theme.color("#D70015")!)
		}
	}

	/// A translucent canvas would show the desktop through the window.
	/// - Parameter color: The window color.
	/// - Returns: The same color with alpha 1.
	private static func opaque(_ color: NSColor) -> NSColor {
		color.alphaComponent < 1 ? color.withAlphaComponent(1) : color
	}

	static let standard = Theme(ThemeConfig())

	/// Makes a color that follows light and dark.
	///
	/// - Parameters:
	///   - light: Hex used in the light appearance.
	///   - dark: Hex used in the dark appearance.
	/// - Returns: A color that switches with the appearance it is drawn in.
	static func dynamic(light: String, dark: String) -> NSColor {
		let lightColor = color(light)!
		let darkColor = color(dark)!
		return NSColor(name: nil) { appearance in
			appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
		}
	}

	// What the System preset draws with. They are dynamic: they follow light and
	// dark by themselves. The surfaces are fixed pairs, so cards stand out from
	// the canvas in both appearances.
	static let systemColors: [String: NSColor] = [
		"windowBackground": dynamic(light: "#ECECEC", dark: "#1F1F1F"),
		"sidebarBackground": dynamic(light: "#E2E2E4", dark: "#262628"),
		"cardBackground": dynamic(light: "#FFFFFF", dark: "#2C2C2E"),
		"cardBorder": .separatorColor,
		"primaryText": .labelColor,
		"secondaryText": .secondaryLabelColor,
		"accentColor": .controlAccentColor,
		"successColor": .systemGreen,
		"warningColor": .systemOrange
	]

	/// Used by the color fields for the System preset. It reads the macOS setting
	/// directly because the app's own appearance may still be the previous theme's.
	/// - Parameter key: A color token.
	/// - Returns: The system color as #RRGGBB in the current appearance.
	static func systemHex(_ key: String) -> String {
		let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
		var hex = "#000000"
		NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
			if let color = systemColors[key], let text = Color(nsColor: color).hexString {
				hex = text
			}
		}
		return hex
	}
}

private struct ThemeKey: EnvironmentKey {
	static let defaultValue = Theme.standard
}

extension EnvironmentValues {
	/// The current theme. A manual key, because @Entry is a macro the Command Line Tools cannot expand.
	var theme: Theme {
		get { self[ThemeKey.self] }
		set { self[ThemeKey.self] = newValue }
	}
}

extension Color {
	/// "#RRGGBB" for the hex field next to a color well; nil if it cannot be expressed.
	var hexString: String? {
		guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
		let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
			Int((min(max($0, 0), 1) * 255).rounded())
		}
		var text = "#" + channels.map { String(format: "%02X", $0) }.joined()
		if rgb.alphaComponent < 0.999 {
			text += String(format: "%02X", Int((rgb.alphaComponent * 255).rounded()))
		}
		return text
	}
}
