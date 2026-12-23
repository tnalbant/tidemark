//
//  SnoozeTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

private final class StubProvider: AppProviding {
	var updatableApps = [App]()
	var appsWithUpdates = [App]()
	var visibleAppsWithUpdates = [App]()
	var hiddenUpdateCount = 0
	var visibleUpdateCount = 0
	func addObserver(_ observer: NSObject, handler: @escaping AppDataStore.ObserverHandler) {}
	func removeObserver(_ observer: NSObject) {}
	func setIgnoredState(_ ignored: Bool, for app: App) {}
}

private func bundle(_ name: String) -> App.Bundle {
	App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.snooze.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/\(name).app"), source: .vendor)
}

private func update(for bundle: App.Bundle) -> App.Update {
	App.Update(app: bundle, remoteVersion: Version(versionNumber: "2.0", buildNumber: nil), minimumOSVersion: nil, source: .vendor, date: nil, releaseNotes: nil, updateAction: .builtIn(block: { _, _ in }))
}

/// An app that has a built-in update when `hasUpdate` is set.
private func app(_ name: String, hasUpdate: Bool = true, ignored: Bool = false) -> App {
	let b = bundle(name)
	return App(bundle: b, update: hasUpdate ? .success(update(for: b)) : nil, isIgnored: ignored)
}

/// Replaces the snooze storage with a throwaway suite and the settings the list needs.
class SnoozeTestCase: XCTestCase {
	private let suiteName = "SnoozeTests.\(UUID().uuidString)"
	private let keys = ["SortOptionsKey", "ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ShowIgnoredUpdatesKey", "ListFilterKey", "SkippedVersionsKey", "IgnoredAppsKey"]
	private var previous = [Any?]()
	private(set) var defaults: UserDefaults!

	override func setUp() {
		super.setUp()
		defaults = UserDefaults(suiteName: suiteName)
		SnoozedUpdates.defaults = defaults
		previous = keys.map { UserDefaults.standard.object(forKey: $0) }
		keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
		UserDefaults.standard.set(true, forKey: "ShowUnsupportedUpdatesKey")
		UserDefaults.standard.set(true, forKey: "IncludeAppsWithLimitedSupportKey")
		UserDefaults.standard.set(true, forKey: "ShowInstalledUpdatesKey")
		UserDefaults.standard.set(1, forKey: "SortOptionsKey")
	}

	override func tearDown() {
		SnoozedUpdates.defaults = .standard
		defaults.removePersistentDomain(forName: suiteName)
		for (key, value) in zip(keys, previous) {
			if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
		}
		super.tearDown()
	}
}

final class SnoozedUpdatesTests: SnoozeTestCase {
	private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

	func testSnoozeAndCancel() {
		SnoozedUpdates.snooze("com.example.a", until: now.addingTimeInterval(100))
		XCTAssertTrue(SnoozedUpdates.isSnoozed("com.example.a", now: now))
		XCTAssertEqual(SnoozedUpdates.snoozedUntil("com.example.a", now: now), now.addingTimeInterval(100))
		XCTAssertFalse(SnoozedUpdates.isSnoozed("com.example.b", now: now))

		SnoozedUpdates.cancel("com.example.a")
		XCTAssertFalse(SnoozedUpdates.isSnoozed("com.example.a", now: now))
		XCTAssertNil(SnoozedUpdates.snoozedUntil("com.example.a", now: now))
	}

	func testExpiredSnoozeCountsAsNotSnoozed() {
		SnoozedUpdates.snooze("com.example.a", until: now)
		XCTAssertFalse(SnoozedUpdates.isSnoozed("com.example.a", now: now), "The end date itself is already over")
		XCTAssertFalse(SnoozedUpdates.isSnoozed("com.example.a", now: now.addingTimeInterval(1)))
		XCTAssertNil(SnoozedUpdates.snoozedUntil("com.example.a", now: now.addingTimeInterval(1)))
		XCTAssertTrue(SnoozedUpdates.isSnoozed("com.example.a", now: now.addingTimeInterval(-1)))
	}

	func testAllReturnsActiveSnoozesOnly() {
		SnoozedUpdates.snooze("com.example.old", until: now.addingTimeInterval(-10))
		SnoozedUpdates.snooze("com.example.new", until: now.addingTimeInterval(10))
		XCTAssertEqual(SnoozedUpdates.all(now: now), ["com.example.new": now.addingTimeInterval(10)])
	}

	func testPruneRemovesExpiredEntries() {
		SnoozedUpdates.snooze("com.example.old", until: now.addingTimeInterval(-10))
		SnoozedUpdates.snooze("com.example.new", until: now.addingTimeInterval(10))
		SnoozedUpdates.pruneExpired(now: now)

		let stored = defaults.dictionary(forKey: "SnoozedUpdatesKey") as? [String: Double]
		XCTAssertEqual(Set(stored?.keys.map { $0 } ?? []), ["com.example.new"])
	}

	func testChangesPostANotification() {
		let posted = expectation(forNotification: .snoozedUpdatesDidChange, object: nil)
		posted.expectedFulfillmentCount = 3
		SnoozedUpdates.snooze("com.example.a", until: now.addingTimeInterval(-5))
		SnoozedUpdates.pruneExpired(now: now)
		SnoozedUpdates.snooze("com.example.a", until: now.addingTimeInterval(5))
		SnoozedUpdates.cancel("com.example.a")
		wait(for: [posted], timeout: 1)
	}

	func testCorruptStoredValueIsNotOverwritten() {
		defaults.set("not a dictionary", forKey: "SnoozedUpdatesKey")

		XCTAssertFalse(SnoozedUpdates.isSnoozed("com.example.a", now: now))
		XCTAssertTrue(SnoozedUpdates.all(now: now).isEmpty)
		SnoozedUpdates.snooze("com.example.a", until: now.addingTimeInterval(10))
		SnoozedUpdates.cancel("com.example.a")
		SnoozedUpdates.pruneExpired(now: now)

		XCTAssertEqual(defaults.string(forKey: "SnoozedUpdatesKey"), "not a dictionary")
		XCTAssertFalse(SnoozedUpdates.isSnoozed("com.example.a", now: now))

		// Once the value is repaired, snoozing works again.
		defaults.removeObject(forKey: "SnoozedUpdatesKey")
		SnoozedUpdates.snooze("com.example.a", until: now.addingTimeInterval(10))
		XCTAssertTrue(SnoozedUpdates.isSnoozed("com.example.a", now: now))
	}

	func testSnoozeSurvivesChangesMadeBehindItsBack() {
		SnoozedUpdates.snooze("com.example.a", until: now.addingTimeInterval(10))
		defaults.removeObject(forKey: "SnoozedUpdatesKey")
		XCTAssertFalse(SnoozedUpdates.isSnoozed("com.example.a", now: now))
	}
}

final class SnoozeDurationTests: XCTestCase {
	private var calendar: Calendar = {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(identifier: "UTC")!
		return calendar
	}()

	private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
		calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
	}

	func testDurationsAreCalendarBased() {
		let start = date(2026, 12, 4)
		XCTAssertEqual(SnoozedUpdates.Duration.oneWeek.end(from: start, calendar: calendar), date(2026, 12, 11))
		XCTAssertEqual(SnoozedUpdates.Duration.twoWeeks.end(from: start, calendar: calendar), date(2026, 12, 18))
		XCTAssertEqual(SnoozedUpdates.Duration.oneMonth.end(from: start, calendar: calendar), date(2027, 1, 4))
	}

	func testOneMonthFromTheEndOfAMonthStaysInTheNextMonth() {
		XCTAssertEqual(SnoozedUpdates.Duration.oneMonth.end(from: date(2027, 1, 31), calendar: calendar), date(2027, 2, 28))
	}

	func testAllDurationsAreOffered() {
		XCTAssertEqual(SnoozedUpdates.Duration.allCases.count, 3)
	}
}

final class SnoozeDataStoreTests: SnoozeTestCase {
	/// A store holding apps that all have a built-in update.
	private func makeStore(_ names: [String]) -> AppDataStore {
		let store = AppDataStore()
		let bundles = names.map(bundle)
		_ = store.set(appBundles: Set(bundles))
		for bundle in bundles {
			_ = store.set(.success(update(for: bundle)), for: bundle)
		}
		return store
	}

	func testSnoozedAppIsExcludedFromEveryUpdateList() {
		let store = makeStore(["Alpha", "Beta"])
		XCTAssertEqual(store.visibleUpdateCount, 2)

		SnoozedUpdates.snooze(bundle("Alpha").bundleIdentifier, until: Date().addingTimeInterval(3600))

		XCTAssertEqual(store.updatableApps.map(\.name), ["Beta"])
		XCTAssertEqual(store.appsWithUpdates.map(\.name), ["Beta"])
		XCTAssertEqual(store.visibleAppsWithUpdates.map(\.name), ["Beta"])
		XCTAssertEqual(store.visibleUpdateCount, 1)
		XCTAssertEqual(store.hiddenUpdateCount, 0)
	}

	func testUpdateComesBackWhenTheSnoozeEnds() {
		let store = makeStore(["Alpha"])
		SnoozedUpdates.snooze(bundle("Alpha").bundleIdentifier, until: Date().addingTimeInterval(0.3))
		XCTAssertEqual(store.visibleUpdateCount, 0)

		let observed = expectation(description: "observers are told about the expiry")
		observed.assertForOverFulfill = false
		let observer = NSObject()
		var calls = 0
		store.addObserver(observer) { _ in
			calls += 1
			// The first call delivers the initial state.
			if calls > 1 { observed.fulfill() }
		}
		let pruned = expectation(forNotification: .snoozedUpdatesDidChange, object: nil)
		wait(for: [pruned, observed], timeout: 5)

		XCTAssertTrue(SnoozedUpdates.all().isEmpty)
		XCTAssertEqual(store.updatableApps.map(\.name), ["Alpha"])
		XCTAssertEqual(store.visibleUpdateCount, 1)
		store.removeObserver(observer)
	}

	func testCancelBringsTheUpdateBack() {
		let store = makeStore(["Alpha"])
		SnoozedUpdates.snooze(bundle("Alpha").bundleIdentifier, until: Date().addingTimeInterval(3600))
		XCTAssertEqual(store.visibleUpdateCount, 0)
		SnoozedUpdates.cancel(bundle("Alpha").bundleIdentifier)
		XCTAssertEqual(store.visibleUpdateCount, 1)
	}

	func testIgnoringASnoozedAppCancelsTheSnooze() {
		let store = makeStore(["Alpha"])
		let alpha = store.apps.first!
		SnoozedUpdates.snooze(alpha.bundleIdentifier, until: Date().addingTimeInterval(3600))
		XCTAssertTrue(alpha.isSnoozed)

		store.setIgnoredState(true, for: alpha)

		XCTAssertFalse(SnoozedUpdates.isSnoozed(alpha.bundleIdentifier))
		XCTAssertNil(store.apps.first?.snoozedUntil)
		XCTAssertTrue(store.apps.first?.isIgnored ?? false)
	}
}

@MainActor
final class SnoozeListModelTests: SnoozeTestCase {

	/// The section title in the language the test host runs in.
	private let snoozedTitle = NSLocalizedString("SnoozedAppsSection", value: "Snoozed", comment: "")
	private var status = AppListModel.ScanStatus(isChecking: false, lastOutcome: nil, lastCheck: nil, summary: .neverChecked)

	private func makeModel() -> AppListModel {
		AppListModel(provider: StubProvider(), status: { [unowned self] in self.status })
	}

	private func names(_ section: ListSection?) -> [String] { section?.rows.map(\.name) ?? [] }

	func testSnoozedAppsGetTheirOwnSectionBetweenUpdatesAndInstalled() throws {
		let model = makeModel()
		model.receive([app("Alpha"), app("Beta"), app("Gamma", hasUpdate: false)])
		XCTAssertEqual(model.sections.count, 2)

		model.snooze(app("Beta"), for: .oneWeek)

		XCTAssertEqual(model.sections.count, 3)
		XCTAssertEqual(names(model.sections[0]), ["Alpha"])
		XCTAssertTrue(model.sections[0].isUpdates)
		XCTAssertEqual(model.sections[1].title, snoozedTitle)
		XCTAssertEqual(names(model.sections[1]), ["Beta"])
		XCTAssertFalse(model.sections[1].isUpdates, "Update All must not be offered on the snoozed section")
		XCTAssertEqual(names(model.sections[2]), ["Gamma"])

		let row = try XCTUnwrap(model.sections[1].rows.first)
		XCTAssertNotNil(row.snoozedUntil)
		XCTAssertNil(row.date)
	}

	func testSnoozedAppsAreListedInAllAndUpdatesButNotInstalled() {
		let model = makeModel()
		model.receive([app("Alpha"), app("Gamma", hasUpdate: false)])
		model.snooze(app("Alpha"), for: .twoWeeks)

		model.filter = .all
		XCTAssertTrue(model.sections.contains { $0.title == snoozedTitle })
		model.filter = .updates
		XCTAssertEqual(model.sections.map(\.title), [snoozedTitle])
		model.filter = .installed
		XCTAssertFalse(model.sections.contains { $0.title == snoozedTitle })
		XCTAssertEqual(model.sections.flatMap(\.rows).map(\.name), ["Gamma"])
	}

	func testAppIsBackInUpdatesAfterTheSnoozeEnds() {
		let model = makeModel()
		model.receive([app("Alpha")])
		SnoozedUpdates.snooze(app("Alpha").bundleIdentifier, until: Date().addingTimeInterval(0.3))
		model.refresh()
		XCTAssertEqual(model.sections.map(\.title), [snoozedTitle])

		Thread.sleep(forTimeInterval: 0.4)
		model.refresh()

		XCTAssertEqual(model.sections.count, 1)
		XCTAssertTrue(model.sections[0].isUpdates)
		XCTAssertNil(model.sections[0].rows.first?.snoozedUntil)
	}

	func testCancelSnoozeMovesTheAppBack() {
		let model = makeModel()
		model.receive([app("Alpha")])
		model.snooze(app("Alpha"), for: .oneMonth)
		XCTAssertTrue(model.hasSnoozed(in: [app("Alpha").identifier]))
		model.cancelSnooze(for: app("Alpha"))
		XCTAssertTrue(model.sections[0].isUpdates)
		XCTAssertFalse(model.hasSnoozed(in: [app("Alpha").identifier]))
	}

	func testIgnoredAppsAndAppsWithoutUpdateCannotBeSnoozed() {
		XCTAssertTrue(app("Alpha").canSnooze)
		XCTAssertFalse(app("Alpha", ignored: true).canSnooze)
		XCTAssertFalse(app("Alpha", hasUpdate: false).canSnooze)

		let model = makeModel()
		model.receive([app("Alpha", ignored: true), app("Beta", hasUpdate: false)])
		let ids: Set = [app("Alpha").identifier, app("Beta").identifier]
		XCTAssertFalse(model.canSnooze(ids))
		model.snooze(ids, for: .oneWeek)
		XCTAssertTrue(SnoozedUpdates.all().isEmpty)
	}

	func testSkippedVersionAndSnoozeBothPutTheUpdateAside() {
		let model = makeModel()
		let alpha = app("Alpha")
		model.receive([alpha, app("Beta")])
		model.snooze(alpha, for: .oneWeek)
		model.skipVersion(of: alpha)
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Beta"], ["Alpha"]], "The app stays, among the installed ones")
		XCTAssertFalse(model.sections[1].isUpdates)
		XCTAssertFalse(alpha.isPendingUpdate)
	}

	func testSeveralAppsAreSnoozedTogetherAndOnlyQualifyingOnes() {
		let model = makeModel()
		model.receive([app("Alpha"), app("Beta"), app("Gamma", hasUpdate: false), app("Delta", ignored: true)])
		let ids = Set(["Alpha", "Beta", "Gamma", "Delta"].map { app($0).identifier })
		model.snooze(ids, for: .oneWeek)
		XCTAssertEqual(Set(SnoozedUpdates.all().keys), [app("Alpha").bundleIdentifier, app("Beta").bundleIdentifier])
	}
}
