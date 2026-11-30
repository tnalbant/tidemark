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

		/// The single lavender accent used by Quiet Pro, independent of the system accent.
		static var accent: NSColor { palette(dark: 0x8B8FFF, light: 0x5F63DF) }

		static var accentSoft: NSColor { palette(dark: 0x8B8FFF, light: 0x5F63DF, alpha: 0.16) }

		/// The accent for small text on the window, sidebar or `accentSoft` chips.
		///
		/// The light accent is only 3.65:1 on its own soft tint, below the 4.5:1 WCAG AA needs for 12 pt
		/// text, so the light variant is a deeper shade of the same lavender. Dark already passes.
		static var accentText: NSColor { palette(dark: 0x8B8FFF, light: 0x4A4EC9) }

		/// The text drawn on a solid `accent` fill.
		///
		/// White on the bright dark-theme lavender is only 2.8:1, so dark mode uses the window
		/// background colour instead (6.7:1). Light mode keeps white (4.8:1).
		static var onAccent: NSColor { palette(dark: 0x101218, light: 0xFFFFFF) }

		static var sidebar: NSColor { palette(dark: 0x151820, light: 0xF5F6F9) }
		static var windowBackground: NSColor { palette(dark: 0x101218, light: 0xFBFBFD) }
		static var surface: NSColor { palette(dark: 0x181C24, light: 0xFFFFFF) }
		static var raisedSurface: NSColor { palette(dark: 0x1D222C, light: 0xF0F2F7) }
		static var border: NSColor { palette(dark: 0x282E3A, light: 0xDDE1E9) }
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