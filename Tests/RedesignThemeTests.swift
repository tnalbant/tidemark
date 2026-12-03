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
}
