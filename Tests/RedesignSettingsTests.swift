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

final class RedesignLocalizationTest: XCTestCase {
	/// Languages without the new texts must show English, never the key itself.
	func testNewInterfaceTextsHaveEnglishFallbacks() throws {
		let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Latest")
		let german = try String(contentsOf: source.appendingPathComponent("Resources/de.lproj/Localizable.strings"), encoding: .utf8)
		let views = source.appendingPathComponent("Interface/SwiftUI")
		let files = try XCTUnwrap(FileManager.default.enumerator(at: views, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
		XCTAssertFalse(files.isEmpty)
		let call = try NSRegularExpression(pattern: "NSLocalizedString\\(\"([^\"]+)\",\\s*(value:)?")
		var bare = Set<String>()
		for file in files {
			let text = try String(contentsOf: file, encoding: .utf8) as NSString
			for match in call.matches(in: text as String, range: NSRange(location: 0, length: text.length)) where match.range(at: 2).location == NSNotFound {
				let key = text.substring(with: match.range(at: 1))
				if !german.contains("\"\(key)\"") { bare.insert(key) }
			}
		}
		XCTAssertEqual(bare.sorted(), [])
	}
}
