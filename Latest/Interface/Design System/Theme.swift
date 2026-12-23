//
//  Theme.swift
//  Latest
//

import AppKit

/// The visual language of the app: spacing, radii and typography.
///
/// All values are derived from a four point grid so that the interface stays consistent.
enum Theme {

	/// Spacing between related elements.
	enum Spacing {
		static let extraSmall: CGFloat = 4
		static let medium: CGFloat = 12
	}

	/// Dynamic colors shared by the native interface.
	enum Color {
		private static func color(_ hex: UInt32) -> NSColor {
			NSColor(
				srgbRed: CGFloat((hex >> 16) & 0xff) / 255.0,
				green: CGFloat((hex >> 8) & 0xff) / 255.0,
				blue: CGFloat(hex & 0xff) / 255.0,
				alpha: 1.0
			)
		}

		private static func palette(dark: UInt32, light: UInt32, alpha: CGFloat = 1.0) -> NSColor {
			NSColor(name: "Latest.Theme.\(dark).\(light).\(alpha)") { appearance in
				let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
				return color(isDark ? dark : light).withAlphaComponent(alpha)
			}
		}

		/// The teal accent of the app icon, independent of the system accent.
		static var accent: NSColor { palette(dark: 0x3ED0BD, light: 0x0C7A6F) }

		static var accentSoft: NSColor {
			NSColor(name: "Latest.Theme.accentSoft") { appearance in
				let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
				return color(isDark ? 0x3ED0BD : 0x0C7A6F).withAlphaComponent(isDark ? 0.18 : 0.14)
			}
		}

		/// The accent for small text on the window, sidebar or `accentSoft` chips.
		///
		/// The light variant is deeper than `accent` so that it keeps 4.5:1 on its own soft tint.
		static var accentText: NSColor { palette(dark: 0x3ED0BD, light: 0x0A6B62) }

		/// The text drawn on a solid `accent` fill.
		static var onAccent: NSColor { palette(dark: 0x04201C, light: 0xFFFFFF) }

		/// Text of list rows. Unlike the system label colors it does not turn white in a highlighted row.
		/// Warning text and symbols, at least 4.5:1 on the surface and on its own soft tint.
		static var warningText: NSColor { palette(dark: 0xFFB340, light: 0x9A4A00) }
		static var text: NSColor { palette(dark: 0xFFFFFF, light: 0x1C1C1E) }
		static var secondaryText: NSColor { palette(dark: 0xAEAEB2, light: 0x55555A) }

		static var sidebar: NSColor { palette(dark: 0x1C1C1E, light: 0xF2F2F7) }
		/// The background of the detail column. It is the calm, lightest layer; the sidebar and the cards stand out from it.
		static var windowBackground: NSColor { palette(dark: 0x1E1E20, light: 0xFFFFFF) }
		/// The cards of the detail column.
		static var card: NSColor { palette(dark: 0x2A2A2D, light: 0xF4F4F6) }
		static var surface: NSColor { palette(dark: 0x1C1C1E, light: 0xFFFFFF) }
		/// The fill of quiet buttons. It stands out from the cards, the sidebar and a selected row.
		static var raisedSurface: NSColor { palette(dark: 0x3A3A3D, light: 0xDFDFE5) }
		static var border: NSColor { palette(dark: 0x38383A, light: 0xDCDCE1) }
	}

	/// Corner radii of the interface elements.
	enum Radius {
		/// The badge for a compact inline status.
		static let badge: CGFloat = 8
		static let card: CGFloat = 14
	}

	/// The fonts used throughout the interface.
	enum Font {
		/// The title of a section.
		static func section() -> NSFont {
			.systemFont(ofSize: 15, weight: .semibold)
		}

		/// Regular content.
		static func body() -> NSFont {
			.systemFont(ofSize: 13)
		}

		/// Secondary information.
		static func caption() -> NSFont {
			.systemFont(ofSize: 11)
		}
	}

}