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

	func testCountsWhatCanBeDone() {
		let store = AppDataStore()
		let new = Version(versionNumber: "2.0", buildNumber: nil)
		let hint = CatalogHint(token: "x", version: new)
		let apps = [
			app("A", .success(new)), app("B", .success(new)), app("C", .success(new), builtIn: false, source: .appStore), app("D", .success(new), builtIn: false, source: .vendor),
			app("E", .failure(.onlyInCatalog(hint))), app("F", .failure(.updateInfoUnavailable)), app("G", .failure(.notManagedByHomebrew)), app("H", .failure(.notManagedByHomebrew), isIgnored: true), app("I", .success(Version(versionNumber: "1.0", buildNumber: nil)))
		]
		_ = store.set(appBundles: Set(apps.map(\.bundle)))
		for app in apps {
			_ = store.set(app.error.map { .failure($0) } ?? .success(App.Update(app: app.bundle, remoteVersion: app.remoteVersion!, minimumOSVersion: nil, source: app.source, date: nil, releaseNotes: nil, updateAction: app.usesBuiltInUpdater ? .builtIn(block: { _, _ in }) : .external(label: app.name, block: { _ in }))), for: app.bundle)
		}
		let model = AppListModel(provider: store, status: { .init(isChecking: false, lastOutcome: .success, lastCheck: nil, summary: .updatesAvailable(count: 4)) })
		model.receive(apps)
		let overview = model.overview
		XCTAssertEqual([overview.updatable, overview.appStore, overview.other], [2, 1, 1])
		XCTAssertEqual([overview.probablyOutdated, overview.failed, overview.unchecked], [1, 1, 1], "Ignored apps do not count")
		XCTAssertEqual(overview.headline, UpdateSummaryState.updatesAvailable(count: 4).text)
		XCTAssertNil(overview.lastCheck)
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
