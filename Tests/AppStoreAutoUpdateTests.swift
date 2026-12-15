//
//  AppStoreAutoUpdateTests.swift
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

/// An app with an update from the given source.
private func app(_ name: String, source: App.Source) -> App {
	let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.appstore.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/\(name).app"), source: source)
	let action: App.Update.Action = source == .appStore ? .external(label: name, block: { _ in }) : .builtIn(block: { _, _ in })
	let update = App.Update(app: bundle, remoteVersion: Version(versionNumber: "2.0", buildNumber: nil), minimumOSVersion: nil, source: source, date: nil, releaseNotes: nil, updateAction: action)
	return App(bundle: bundle, update: .success(update), isIgnored: false)
}

final class AppStoreAutoUpdateTests: XCTestCase {

	func testStateFromStoredValues() {
		XCTAssertEqual(AppStoreAutoUpdate.state(from: true), .on)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: false), .off)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: NSNumber(value: 1)), .on)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: NSNumber(value: 0)), .off)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: "YES"), .on)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: " true "), .on)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: "0"), .off)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: "no"), .off)
	}

	func testMissingOrOddValuesAreUnknown() {
		XCTAssertEqual(AppStoreAutoUpdate.state(from: nil), .unknown)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: "maybe"), .unknown)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: [1]), .unknown)
		XCTAssertEqual(AppStoreAutoUpdate.state(from: Date()), .unknown)
	}

	func testOpenAppStoreIsOfferedOnlyWhenItHelps() {
		XCTAssertTrue(AppStoreAutoUpdate.offersToOpenAppStore(for: .off, isManaged: false))
		XCTAssertTrue(AppStoreAutoUpdate.offersToOpenAppStore(for: .unknown, isManaged: false))
		XCTAssertFalse(AppStoreAutoUpdate.offersToOpenAppStore(for: .on, isManaged: false))
		XCTAssertFalse(AppStoreAutoUpdate.offersToOpenAppStore(for: .off, isManaged: true))
	}

	func testNotesFollowTheState() {
		let managed = AppStoreAutoUpdate.noteText(for: .off, isManaged: true)
		let on = AppStoreAutoUpdate.noteText(for: .on, isManaged: false)
		let off = AppStoreAutoUpdate.noteText(for: .off, isManaged: false)
		XCTAssertEqual(off, AppStoreAutoUpdate.noteText(for: .unknown, isManaged: false))
		XCTAssertEqual(Set([managed, on, off]).count, 3)
	}

	func testUpdatesPageAddress() {
		XCTAssertEqual(AppStoreAutoUpdate.updatesPageURL.scheme, "macappstore")
		XCTAssertEqual(AppStoreAutoUpdate.updatesPageURL.host, "showUpdatesPage")
	}

	func testOnlyVisibleAppStoreUpdatesAreCounted() {
		let provider = StubProvider()
		provider.appsWithUpdates = [app("Hidden", source: .appStore)]
		provider.visibleAppsWithUpdates = [app("Store", source: .appStore), app("Brew", source: .homebrew), app("Spark", source: .sparkle)]
		XCTAssertEqual(AppStoreAutoUpdate.appsWithUpdates(in: provider).map(\.name), ["Store"])
	}

	@MainActor
	func testListModelCountsAppStoreUpdates() {
		let provider = StubProvider()
		let apps = [app("Store", source: .appStore), app("Other", source: .appStore), app("Brew", source: .homebrew)]
		provider.visibleAppsWithUpdates = apps
		provider.updatableApps = apps.filter(\.usesBuiltInUpdater)
		let model = AppListModel(provider: provider, status: { AppListModel.ScanStatus(isChecking: false, lastOutcome: nil, lastCheck: nil, summary: .neverChecked) })
		model.receive(apps)
		XCTAssertEqual(model.appStoreUpdateCount, 2)
		XCTAssertEqual(model.updatableCount, 1)
	}
}
