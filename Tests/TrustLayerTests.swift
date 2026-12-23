//
//  TrustLayerTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

// MARK: - Helpers

private func makeBundle(version: String, identifier: String = "com.example.trust") -> App.Bundle {
	App.Bundle(
		version: Version(versionNumber: version, buildNumber: nil),
		name: "Trust Test",
		bundleIdentifier: identifier,
		fileURL: URL(fileURLWithPath: "/Applications/\(identifier).app"),
		source: .vendor
	)
}

private func makeUpdate(for bundle: App.Bundle, remote: String) -> App.Update {
	App.Update(
		app: bundle,
		remoteVersion: Version(versionNumber: remote, buildNumber: nil),
		minimumOSVersion: nil,
		source: .vendor,
		date: nil,
		releaseNotes: nil,
		updateAction: .external(label: "Trust Test", block: { _ in })
	)
}

// MARK: - Summary state

final class UpdateSummaryStateTest: XCTestCase {

	private func state(checking: Bool = false, _ outcome: UpdateCheckOutcome?, visible: Int = 0, hidden: Int = 0) -> UpdateSummaryState {
		UpdateSummaryState.make(isChecking: checking, lastOutcome: outcome, visibleUpdateCount: visible, hiddenUpdateCount: hidden)
	}

	func testCheckingWinsOverEverything() {
		XCTAssertEqual(state(checking: true, nil), .checking)
		XCTAssertEqual(state(checking: true, .success, visible: 2, hidden: 1), .checking)
	}

	func testNeverCheckedIsNotUpToDate() {
		XCTAssertEqual(state(nil), .neverChecked)
		XCTAssertFalse(state(nil).isUpToDate)
		XCTAssertEqual(state(nil, hidden: 3), .neverChecked)
	}

	func testUpToDateOnlyAfterSuccessWithNothingHidden() {
		XCTAssertEqual(state(.success), .upToDate)
		XCTAssertTrue(state(.success).isUpToDate)
	}

	func testVisibleUpdatesAreReported() {
		XCTAssertEqual(state(.success, visible: 4), .updatesAvailable(count: 4))
		XCTAssertEqual(state(.partial(failedApps: 1), visible: 2, hidden: 5), .updatesAvailable(count: 2))
		XCTAssertEqual(state(nil, visible: 1), .updatesAvailable(count: 1))
	}

	func testHiddenUpdatesPreventUpToDate() {
		XCTAssertEqual(state(.success, hidden: 2), .hiddenUpdates(count: 2))
		XCTAssertEqual(state(.partial(failedApps: 1), hidden: 2), .hiddenUpdates(count: 2))
		XCTAssertFalse(state(.success, hidden: 1).isUpToDate)
	}

	func testPartialAndFailedOutcomes() {
		XCTAssertEqual(state(.partial(failedApps: 3)), .partial(failedApps: 3))
		XCTAssertEqual(state(.failed(failedApps: 7)), .failed(failedApps: 7))
		XCTAssertFalse(state(.partial(failedApps: 3)).isUpToDate)
		XCTAssertFalse(state(.failed(failedApps: 7)).isUpToDate)
	}

	/// Updates that were found must not hide that some apps could not be checked.
	func testFailedChecksAreNamedNextToUpdates() {
		let partial = UpdateCheckOutcome.partial(failedApps: 6)
		XCTAssertEqual(state(partial, visible: 10).failureNote(for: partial), UpdateSummaryState.partial(failedApps: 6).text)
		XCTAssertNotNil(state(partial, hidden: 1).failureNote(for: partial))
		XCTAssertNil(state(partial).failureNote(for: partial), "The state says it already")
		XCTAssertNil(state(.success, visible: 10).failureNote(for: .success))
		XCTAssertNil(state(checking: true, partial, visible: 10).failureNote(for: partial))
	}

	func testNothingToCheckIsNotUpToDate() {
		XCTAssertEqual(UpdateCheckOutcome.make(completedChecks: 0, failedApps: 0), .nothingToCheck)
		XCTAssertFalse(UpdateCheckOutcome.nothingToCheck.allowsUpToDateState)
		XCTAssertEqual(state(.nothingToCheck), .nothingToCheck)
		XCTAssertFalse(state(.nothingToCheck).isUpToDate)
	}

	func testTextExistsForEveryState() {
		let states: [UpdateSummaryState] = [.checking, .neverChecked, .updatesAvailable(count: 2), .upToDate, .hiddenUpdates(count: 1), .partial(failedApps: 2), .failed(failedApps: 2), .nothingToCheck]
		for state in states {
			XCTAssertFalse(state.text.isEmpty)
		}
	}
}

// MARK: - Version display

final class VersionInformationDisplayTest: XCTestCase {

	func testInstalledAppShowsOnlyInstalledVersion() {
		// The remote version (29.0.2) is older than the installed one: no update, no arrow.
		let bundle = makeBundle(version: "32.2.2")
		let app = App(bundle: bundle, update: .success(makeUpdate(for: bundle, remote: "29.0.2")), isIgnored: false)
		XCTAssertFalse(app.updateAvailable)
		let information = try! XCTUnwrap(app.localizedVersionInformation)
		XCTAssertEqual(information.compact(updateAvailable: app.updateAvailable), "32.2.2")
	}

	func testAvailableUpdateShowsBothVersions() {
		let bundle = makeBundle(version: "1.0")
		let app = App(bundle: bundle, update: .success(makeUpdate(for: bundle, remote: "2.0")), isIgnored: false)
		XCTAssertTrue(app.updateAvailable)
		let text = try! XCTUnwrap(app.localizedVersionInformation).compact(updateAvailable: app.updateAvailable)
		XCTAssertTrue(text.contains("1.0"))
		XCTAssertTrue(text.contains("2.0"))
	}

	func testNoRemoteVersionShowsInstalledVersion() {
		let app = App(bundle: makeBundle(version: "3.1"), update: nil, isIgnored: false)
		XCTAssertEqual(try! XCTUnwrap(app.localizedVersionInformation).compact(updateAvailable: false), "3.1")
	}
}

// MARK: - Detail refresh

final class DetailRefreshTest: XCTestCase {

	func testNothingSelectedNeedsRefresh() {
		let app = App(bundle: makeBundle(version: "1.0"), update: nil, isIgnored: false)
		XCTAssertTrue(App.needsDetailRefresh(from: nil, to: app))
	}

	func testUnchangedAppDoesNotNeedRefresh() {
		let bundle = makeBundle(version: "1.0")
		let old = App(bundle: bundle, update: .success(makeUpdate(for: bundle, remote: "2.0")), isIgnored: false)
		let new = App(bundle: bundle, update: .success(makeUpdate(for: bundle, remote: "2.0")), isIgnored: false)
		XCTAssertFalse(App.needsDetailRefresh(from: old, to: new))
	}

	func testAppReplacedAfterUpdateNeedsRefresh() {
		let oldBundle = makeBundle(version: "1.0")
		let old = App(bundle: oldBundle, update: .success(makeUpdate(for: oldBundle, remote: "2.0")), isIgnored: false)
		let newBundle = makeBundle(version: "2.0")
		let new = App(bundle: newBundle, update: .success(makeUpdate(for: newBundle, remote: "2.0")), isIgnored: false)
		XCTAssertEqual(old.identifier, new.identifier)
		XCTAssertTrue(App.needsDetailRefresh(from: old, to: new))
	}

	func testChangedUpdateStateNeedsRefresh() {
		let bundle = makeBundle(version: "1.0")
		let old = App(bundle: bundle, update: nil, isIgnored: false)
		let new = App(bundle: bundle, update: .success(makeUpdate(for: bundle, remote: "2.0")), isIgnored: false)
		XCTAssertTrue(App.needsDetailRefresh(from: old, to: new))
		XCTAssertTrue(App.needsDetailRefresh(from: old, to: old.with(ignoredState: true)))
	}

	func testDifferentIdentifierNeedsRefresh() {
		let a = App(bundle: makeBundle(version: "1.0", identifier: "com.example.a"), update: nil, isIgnored: false)
		let b = App(bundle: makeBundle(version: "1.0", identifier: "com.example.b"), update: nil, isIgnored: false)
		XCTAssertTrue(App.needsDetailRefresh(from: a, to: b))
	}
}

// MARK: - Stale scan results

final class StaleScanResultTest: XCTestCase {

	func testStaleResultDoesNotOverwriteNewerBundle() {
		let store = AppDataStore()
		let oldBundle = makeBundle(version: "1.0")
		let newBundle = makeBundle(version: "2.0")

		// Library read the old bundle, a scan starts, the app is updated on disk and the library refreshes.
		_ = store.set(appBundles: [oldBundle])
		_ = store.set(appBundles: [newBundle])

		// The scan that started with the old bundle now delivers its result.
		let staleUpdate = makeUpdate(for: oldBundle, remote: "2.0")
		XCTAssertNil(store.set(.success(staleUpdate), for: oldBundle))

		let stored = store.apps.first
		XCTAssertEqual(stored?.version, newBundle.version)
		XCTAssertFalse(stored?.updateAvailable ?? true)
		XCTAssertEqual(store.visibleAppsWithUpdates.count, 0)
	}

	func testCurrentResultIsStored() {
		let store = AppDataStore()
		let bundle = makeBundle(version: "1.0")
		_ = store.set(appBundles: [bundle])

		let app = store.set(.success(makeUpdate(for: bundle, remote: "2.0")), for: bundle)
		XCTAssertNotNil(app)
		XCTAssertEqual(store.apps.first?.remoteVersion, Version(versionNumber: "2.0", buildNumber: nil))
	}
}
