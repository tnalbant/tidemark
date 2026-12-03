//
//  RedesignSettingsTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

@MainActor
final class RedesignSettingsTest: XCTestCase {
	func testSettingsHaveThreeTabsInOrder() {
		let tabs = SettingsWindowManager.makeTabController()
		XCTAssertEqual(tabs.tabViewItems.map(\.label), [
			SettingsStrings.table("JNL-bS-gzr.title", "General"),
			NSLocalizedString("AutomationSettingsTab", value: "Automation", comment: ""),
			SettingsStrings.table("MRG-cS-c2g.title", "Locations")
		])
		XCTAssertEqual(tabs.tabStyle, .toolbar)
	}

	func testApplicationFoldersHaveFriendlyNames() {
		XCTAssertTrue(LocationsModel.displayName(for: URL(fileURLWithPath: "/Applications")).contains("(/Applications)"))
		let own = FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask)[0]
		XCTAssertTrue(LocationsModel.displayName(for: own).contains("(~/Applications)"))
		XCTAssertEqual(LocationsModel.displayName(for: URL(fileURLWithPath: "/tmp/Other Apps")), "Other Apps")
	}
}
