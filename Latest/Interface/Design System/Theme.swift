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
		static let small: CGFloat = 8
		static let medium: CGFloat = 12
		static let large: CGFloat = 16
		static let extraLarge: CGFloat = 20
		static let huge: CGFloat = 24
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

		static var sidebar: NSColor { palette(dark: 0x1C1C1E, light: 0xF2F2F7) }
		static var windowBackground: NSColor { palette(dark: 0x000000, light: 0xF2F2F7) }
		static var surface: NSColor { palette(dark: 0x1C1C1E, light: 0xFFFFFF) }
		static var raisedSurface: NSColor { palette(dark: 0x2C2C2E, light: 0xE9E9EE) }
		static var border: NSColor { palette(dark: 0x38383A, light: 0xDCDCE1) }
		static var success: NSColor { .systemGreen }
		static var warning: NSColor { .systemOrange }
	}

	/// Corner radii of the interface elements.
	enum Radius {
		static let control: CGFloat = 6
		/// The badge for a compact inline status.
		static let badge: CGFloat = 8
		static let row: CGFloat = 12
		static let card: CGFloat = 14
		static let panel: CGFloat = 16
		static let hero: CGFloat = 20
	}

	/// The fonts used throughout the interface.
	enum Font {
		/// The title of a window or a detail view.
		static func title() -> NSFont {
			.systemFont(ofSize: 20, weight: .semibold)
		}

		/// A large detail title.
		static func display() -> NSFont {
			.systemFont(ofSize: 24, weight: .semibold)
		}

		/// The title of an application row.
		static func rowTitle() -> NSFont {
			.systemFont(ofSize: 13, weight: .semibold)
		}

		/// A large sidebar headline.
		static func headline() -> NSFont {
			.systemFont(ofSize: 23, weight: .semibold)
		}

		/// The small uppercase label above the sidebar headline.
		static func eyebrow() -> NSFont {
			.systemFont(ofSize: 11, weight: .semibold)
		}

		/// The title of a section.
		static func section() -> NSFont {
			.systemFont(ofSize: 15, weight: .semibold)
		}

		/// The title inside a release-note card.
		static func noteTitle() -> NSFont {
			.systemFont(ofSize: 13, weight: .semibold)
		}

		/// Body copy inside a release-note card.
		static func noteBody() -> NSFont {
			.systemFont(ofSize: 12)
		}

		/// A prominent version string.
		static func version() -> NSFont {
			.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
		}

		/// Regular content.
		static func body() -> NSFont {
			.systemFont(ofSize: 13)
		}

		/// Secondary information.
		static func caption() -> NSFont {
			.systemFont(ofSize: 11)
		}

		/// Versions and counters, which should not change width while updating.
		static func numeric() -> NSFont {
			.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
		}
	}

}