//
//  OverviewTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class WelcomeTests: XCTestCase {
	private var suite: UserDefaults!
	private var suiteName = ""

	override func setUp() {
		suiteName = "WelcomeTests-\(UUID().uuidString)"
		suite = UserDefaults(suiteName: suiteName)
		Welcome.defaults = suite
	}

	override func tearDown() {
		Welcome.defaults = .standard
		suite.removePersistentDomain(forName: suiteName)
	}

	func testOnlyNewUsersAreGreeted() {
		XCTAssertFalse(Welcome.isPending, "Nothing is decided yet")
		Welcome.prepare(hasCheckedBefore: true)
		XCTAssertFalse(Welcome.isPending)
		Welcome.prepare(hasCheckedBefore: false)
		XCTAssertFalse(Welcome.isPending, "It is decided once")
	}

	func testIntroductionStaysUntilItIsRead() {
		Welcome.prepare(hasCheckedBefore: false)
		XCTAssertTrue(Welcome.isPending)
		// The first check has run by the next launch.
		Welcome.prepare(hasCheckedBefore: true)
		XCTAssertTrue(Welcome.isPending)
		Welcome.finish()
		XCTAssertFalse(Welcome.isPending)
	}
}

@MainActor
final class OverviewTests: XCTestCase {

	private func app(_ name: String, _ result: Result<Version, LatestError>?, builtIn: Bool = true, source: App.Source = .sparkle, isIgnored: Bool = false) -> App {
		let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.overview.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/Overview-\(name).app"), source: source)
		let update = result.map { result in
			result.map { App.Update(app: bundle, remoteVersion: $0, minimumOSVersion: nil, source: source, date: nil, releaseNotes: nil, updateAction: builtIn ? .builtIn(block: { _, _ in }) : .external(label: name, block: { _ in })) }.mapError { $0 as Error }
		}
		return App(bundle: bundle, update: update, isIgnored: isIgnored)
	}

	/// The overview names the groups that are easily overlooked, with the numbers of the list.
	func testGroupsMatchTheList() {
		let new = Version(versionNumber: "2.0", buildNumber: nil)
		let apps = [
			app("A", .success(new)), app("C", .success(new), builtIn: false, source: .appStore),
			app("E", .failure(.onlyInCatalog(CatalogHint(token: "x", version: new)))), app("F", .failure(.updateInfoUnavailable)),
			app("G", .failure(.notManagedByHomebrew)), app("H", .failure(.notManagedByHomebrew), isIgnored: true), app("I", .success(Version(versionNumber: "1.0", buildNumber: nil)))
		]
		let model = AppListModel(provider: AppDataStore(), status: { .init(isChecking: false, lastOutcome: .success, lastCheck: nil, summary: .updatesAvailable(count: 2)) })
		model.receive(apps)
		XCTAssertEqual(model.overview.groups.map(\.kind), [.outdated, .failed, .unchecked], "Updates are counted by the list, ignored and current apps need no look")
		for group in model.overview.groups {
			XCTAssertEqual(model.sections.first { $0.kind == group.kind }?.rows.count, group.count, group.id)
			XCTAssertFalse(OverviewText.explanation(of: group.kind).isEmpty, group.id)
		}
		model.query = "nothing has this name"
		XCTAssertEqual(model.overview.groups.count, 3, "A search does not change the overview")
	}

	func testNothingToLookAt() {
		XCTAssertTrue(ListOverview().groups.isEmpty)
		XCTAssertTrue(ListOverview(apps: [app("A", .success(Version(versionNumber: "2.0", buildNumber: nil))), app("B", nil)]).groups.isEmpty)
	}

	/// The button says what it does, because only some updates are installed by Tidemark.
	func testUpdateButtonNamesWhatHappens() {
		let new = Version(versionNumber: "2.0", buildNumber: nil)
		let update = NSLocalizedString("UpdateAction", comment: ""), open = NSLocalizedString("OpenAction", comment: "")
		XCTAssertEqual(app("A", .success(new)).shortUpdateTitle, update)
		XCTAssertNil(app("A", .success(new)).externalUpdateNote)
		XCTAssertEqual(app("B", .success(new), builtIn: false, source: .vendor).shortUpdateTitle, open)
		XCTAssertEqual(app("B", .success(new), builtIn: false, source: .vendor).externalUpdateNote?.contains("B"), true)
		XCTAssertEqual(app("C", .success(new), builtIn: false, source: .appStore).shortUpdateTitle, "App Store")
		XCTAssertNotEqual(app("D", .success(new), builtIn: false, source: .github).shortUpdateTitle, update)
	}

	func testReleaseDatesInTheFutureAreIgnored() {
		func date(_ offset: TimeInterval) -> Date? {
			let bundle = self.app("A", nil).bundle
			let update = App.Update(app: bundle, remoteVersion: Version(versionNumber: "2.0", buildNumber: nil), minimumOSVersion: nil, source: .sparkle, date: Date().addingTimeInterval(offset), releaseNotes: nil, updateAction: .builtIn(block: { _, _ in }))
			return App(bundle: bundle, update: .success(update), isIgnored: false).latestUpdateDate
		}
		XCTAssertNotNil(date(-3600))
		XCTAssertNotNil(date(3600), "Time zones differ")
		XCTAssertNil(date(180 * 24 * 3600))
	}
}
