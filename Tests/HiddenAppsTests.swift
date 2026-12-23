//
//  HiddenAppsTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class HiddenAppsTests: XCTestCase {
	private let keys = ["SkippedVersionsKey", "IgnoredAppsKey"]
	private var previous = [Any?]()

	override func setUp() {
		previous = keys.map { UserDefaults.standard.object(forKey: $0) }
		keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
	}

	override func tearDown() {
		for (key, value) in zip(keys, previous) {
			if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
		}
	}

	func testItemsHaveNamesAndAreSorted() {
		let items = HiddenItem.all(names: ["com.b": "Beta", "com.a": "alpha"], skipped: ["com.b": "2.0", "com.a": "3.0"], snoozed: ["com.a": Date()], ignored: ["com.gone"])
		XCTAssertNil(items.first?.path)
		XCTAssertEqual(HiddenItem.all(names: [:], paths: ["com.a": "/Applications/A.app"], skipped: ["com.a": "3.0"], snoozed: [:], ignored: ["com.gone"]).map(\.path), ["/Applications/A.app", nil], "The icon comes from the installed app")
		XCTAssertEqual(items.filter { $0.kind == .skipped }.map(\.name), ["alpha", "Beta"])
		XCTAssertEqual(items.first { $0.kind == .skipped }?.detail, "3.0")
		XCTAssertEqual(items.first { $0.kind == .ignored }?.name, "com.gone", "An app that is gone can still be brought back")
		XCTAssertEqual(Set(items.map(\.id)).count, items.count, "One app can be put aside in several ways")
	}

	func testSkippedVersionsAreListedAndUndone() {
		SkippedVersions.skip(Version(versionNumber: "2.0", buildNumber: "20"), for: "com.a")
		SkippedVersions.skip(Version(versionNumber: nil, buildNumber: "99"), for: "com.b")
		XCTAssertEqual(SkippedVersions.all(), ["com.a": "2.0", "com.b": "99"])
		let changed = expectation(forNotification: SkippedVersions.didChange, object: nil)
		SkippedVersions.reset(for: "com.a")
		wait(for: [changed], timeout: 1)
		XCTAssertEqual(SkippedVersions.all(), ["com.b": "99"])
	}

	func testIgnoredAppsCanBeBroughtBackByIdentifier() throws {
		UserDefaults.standard.set(["com.example.hidden", "com.gone"], forKey: "IgnoredAppsKey")
		let store = AppDataStore()
		let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: "Hidden", bundleIdentifier: "com.example.hidden", fileURL: URL(fileURLWithPath: "/Applications/Hidden.app"), source: .none)
		_ = store.set(appBundles: [bundle])
		XCTAssertEqual(store.apps.first?.isIgnored, true)
		store.stopIgnoring("com.example.hidden")
		store.stopIgnoring("com.gone")
		XCTAssertEqual(store.apps.first?.isIgnored, false)
		XCTAssertEqual(AppDataStore.ignoredBundleIdentifiers, [])
	}
}
