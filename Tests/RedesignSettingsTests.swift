//
//  RedesignSettingsTests.swift
//  LatestTests
//

import UserNotifications
import XCTest
@testable import Latest

@MainActor
final class RedesignSettingsTest: XCTestCase {
	func testSettingsHaveTheirTabsInOrder() {
		let tabs = SettingsWindowManager.makeTabController()
		XCTAssertEqual(tabs.tabViewItems.map(\.label), [
			SettingsStrings.table("JNL-bS-gzr.title", "General"),
			NSLocalizedString("AutomationSettingsTab", value: "Automation", comment: ""),
			NSLocalizedString("NotificationsSettingsTab", value: "Notifications", comment: ""),
			NSLocalizedString("HiddenSettingsTab", value: "Hidden", comment: ""),
			SettingsStrings.table("MRG-cS-c2g.title", "Locations")
		])
		XCTAssertEqual(tabs.tabStyle, .toolbar)
		// The details open the automation tab by its position.
		XCTAssertEqual(tabs.tabViewItems[SettingsWindowManager.Tab.automation.rawValue].label, NSLocalizedString("AutomationSettingsTab", value: "Automation", comment: ""))
	}

	/// The settings speak up only when something about the permission needs attention.
	func testAllowedNotificationsNeedNoText() {
		XCTAssertNil(NotificationSettingsView.text(for: .authorized))
		for status in [UNAuthorizationStatus.denied, .notDetermined, .provisional] {
			XCTAssertEqual(NotificationSettingsView.text(for: status)?.isEmpty, false)
		}
	}

	func testOnlyAddedFoldersCanBeRemoved() {
		let key = "directoryPaths"
		let previous = UserDefaults.standard.stringArray(forKey: key)
		defer { UserDefaults.standard.set(previous, forKey: key) }
		UserDefaults.standard.set(["/tmp/Other Apps"], forKey: key)
		let model = LocationsModel()
		XCTAssertEqual(model.urls.filter(model.canRemove).map(\.lastPathComponent), ["Other Apps"])
		for url in model.urls { model.remove(url) }
		XCTAssertFalse(model.urls.isEmpty, "The folders of the system stay")
		XCTAssertFalse(model.urls.contains { model.canRemove($0) })
	}

	func testApplicationFoldersHaveFriendlyNames() {
		XCTAssertTrue(LocationsModel.displayName(for: URL(fileURLWithPath: "/Applications")).contains("(/Applications)"))
		let own = FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask)[0]
		XCTAssertTrue(LocationsModel.displayName(for: own).contains("(~/Applications)"))
		XCTAssertEqual(LocationsModel.displayName(for: URL(fileURLWithPath: "/tmp/Other Apps")), "Other Apps")
	}
}

final class RedesignLocalizationTest: XCTestCase {
	/// Languages without a text must show English, never the key itself.
	func testEveryTextHasATranslationOrAnEnglishFallback() throws {
		let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Latest")
		let resources = source.appendingPathComponent("Resources")
		let languages = try FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil).filter { $0.pathExtension == "lproj" && $0.lastPathComponent != "Base.lproj" }
		XCTAssertGreaterThan(languages.count, 40)
		var keys = [String: Set<String>]()
		for language in languages {
			for table in ["Localizable.strings", "Localizable.stringsdict"] {
				let entries = NSDictionary(contentsOf: language.appendingPathComponent(table)) as? [String: Any] ?? [:]
				keys[language.lastPathComponent, default: []].formUnion(entries.keys)
			}
		}

		let files = try XCTUnwrap(FileManager.default.enumerator(at: source, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
		XCTAssertGreaterThan(files.count, 50)
		let call = try NSRegularExpression(pattern: "NSLocalizedString\\(\\s*\"([^\"]+)\",\\s*(value:)?")
		var bare = Set<String>()
		var used = Set<String>()
		for file in files {
			let text = try String(contentsOf: file, encoding: .utf8) as NSString
			for match in call.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
				let key = text.substring(with: match.range(at: 1))
				used.insert(key)
				if match.range(at: 2).location == NSNotFound, keys.values.contains(where: { !$0.contains(key) }) { bare.insert(key) }
			}
		}
		XCTAssertEqual(bare.sorted(), [], "These need a `value:`, or a translation in every language")

		// The two languages the app is made in are complete.
		for language in ["en.lproj", "tr.lproj"] {
			XCTAssertEqual(used.subtracting(keys[language] ?? []).sorted(), [], "Missing in \(language)")
		}
	}
}
