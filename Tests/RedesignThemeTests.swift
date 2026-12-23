//
//  RedesignThemeTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class RedesignThemeTest: XCTestCase {
	private func hex(_ color: NSColor, _ name: NSAppearance.Name) -> UInt32 {
		var result: UInt32 = 0
		NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
			let c = color.usingColorSpace(.sRGB)!
			result = UInt32((c.redComponent * 255).rounded()) << 16
				| UInt32((c.greenComponent * 255).rounded()) << 8
				| UInt32((c.blueComponent * 255).rounded())
		}
		return result
	}

	func testAccentMatchesApprovedTeal() {
		XCTAssertEqual(hex(Theme.Color.accent, .aqua), 0x0C7A6F)
		XCTAssertEqual(hex(Theme.Color.accent, .darkAqua), 0x3ED0BD)
	}

	/// The list highlights the selected row itself; its text must not turn white on the soft tint.
	func testRowTextStaysReadableOnTheSelectionTint() {
		func channels(_ value: UInt32) -> [Double] { [16, 8, 0].map { Double((value >> $0) & 0xff) / 255 } }
		func luminance(_ c: [Double]) -> Double {
			let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
			return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
		}
		for appearance in [NSAppearance.Name.aqua, .darkAqua] {
			let alpha = appearance == .darkAqua ? 0.18 : 0.14
			let tint = zip(channels(hex(Theme.Color.accent, appearance)), channels(hex(Theme.Color.surface, appearance))).map { $0 * alpha + $1 * (1 - alpha) }
			for color in [Theme.Color.text, Theme.Color.secondaryText] {
				let pair = [luminance(channels(hex(color, appearance))), luminance(tint)].sorted()
				XCTAssertGreaterThanOrEqual((pair[1] + 0.05) / (pair[0] + 0.05), 4.5, appearance.rawValue)
			}
		}
	}
	/// The Intel badge and warning notes use small warning text on the surface and on the badge's own tint.
	func testWarningTextIsReadable() {
		func channels(_ value: UInt32) -> [Double] { [16, 8, 0].map { Double((value >> $0) & 0xff) / 255 } }
		func luminance(_ c: [Double]) -> Double {
			let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
			return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
		}
		for appearance in [NSAppearance.Name.aqua, .darkAqua] {
			let warning = channels(hex(Theme.Color.warningText, appearance))
			let surface = channels(hex(Theme.Color.surface, appearance))
			let tint = zip(warning, surface).map { $0 * 0.12 + $1 * 0.88 }
			for background in [surface, tint] {
				let pair = [luminance(warning), luminance(background)].sorted()
				XCTAssertGreaterThanOrEqual((pair[1] + 0.05) / (pair[0] + 0.05), 4.5, appearance.rawValue)
			}
		}
	}

	/// The cards of the detail column use the accent, warnings and plain text in small sizes.
	func testTextIsReadableOnTheDetailCards() {
		func channels(_ value: UInt32) -> [Double] { [16, 8, 0].map { Double((value >> $0) & 0xff) / 255 } }
		func luminance(_ c: [Double]) -> Double {
			let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
			return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
		}
		for appearance in [NSAppearance.Name.aqua, .darkAqua] {
			for background in [Theme.Color.card, Theme.Color.windowBackground] {
				for color in [Theme.Color.text, Theme.Color.secondaryText, Theme.Color.accentText, Theme.Color.warningText] {
					let pair = [luminance(channels(hex(color, appearance))), luminance(channels(hex(background, appearance)))].sorted()
					XCTAssertGreaterThanOrEqual((pair[1] + 0.05) / (pair[0] + 0.05), 4.5, appearance.rawValue)
				}
			}
		}
	}
}
