//
//  AuditRegressionTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class UpdateCheckOutcomeRegressionTest: XCTestCase {
	func testOutcomeDistinguishesSuccessPartialAndFailure() {
		XCTAssertEqual(UpdateCheckOutcome.make(completedChecks: 10, failedApps: 0), .success)
		XCTAssertEqual(UpdateCheckOutcome.make(completedChecks: 10, failedApps: 2), .partial(failedApps: 2))
		XCTAssertEqual(UpdateCheckOutcome.make(completedChecks: 10, failedApps: 10), .failed(failedApps: 10))
		XCTAssertTrue(UpdateCheckOutcome.success.allowsUpToDateState)
		XCTAssertFalse(UpdateCheckOutcome.partial(failedApps: 1).allowsUpToDateState)
		XCTAssertFalse(UpdateCheckOutcome.failed(failedApps: 1).allowsUpToDateState)
	}
}

final class AppStorePolicyRegressionTest: XCTestCase {
	private func bundle(source: App.Source) -> App.Bundle {
		App.Bundle(
			version: Version(versionNumber: "1.0", buildNumber: nil),
			name: "Policy Test",
			bundleIdentifier: "com.example.policy-test",
			fileURL: URL(fileURLWithPath: "/Applications/Policy Test.app"),
			source: source
		)
	}

	func testAppStoreAppsAreCheckedButNotUpdatedInApp() {
		let appBundle = bundle(source: .appStore)
		let app = App(bundle: appBundle, update: nil, isIgnored: false)
		XCTAssertTrue(app.supported)
		XCTAssertEqual(App.Source.appStore.supportState, .limited)
		XCTAssertTrue(UpdateCheckCoordinator.operation(forChecking: appBundle, repository: nil) { _ in } is AppStoreUpdateCheckerOperation)
	}

	func testAppStoreLookupDecodesAndOpensTheStorePage() throws {
		let json = """
		{"resultCount":1,"results":[{"version":"14.2","releaseNotes":"Fixes <b>bugs</b>\\n& more","currentVersionReleaseDate":"2026-11-20T08:00:00Z","trackViewUrl":"https://apps.apple.com/tr/app/pages/id409201541?mt=12","minimumOsVersion":"15.0"}]}
		"""
		let entry = try XCTUnwrap(JSONDecoder().decode(AppStoreLookup.self, from: Data(json.utf8)).results.first)
		XCTAssertEqual(entry.versionNumber, "14.2")
		XCTAssertEqual(entry.pageURL.scheme, "macappstore")
		XCTAssertEqual(entry.pageURL.host, "apps.apple.com")
		XCTAssertNotNil(entry.date)
		XCTAssertEqual(entry.minimumOSVersion?.majorVersion, 15)
		guard case .html(let html) = entry.releaseNotes else { return XCTFail("Expected HTML notes") }
		XCTAssertEqual(html, "Fixes &lt;b&gt;bugs&lt;/b&gt;<br>&amp; more")
	}

	func testAppStoreLookupRejectsForeignPages() {
		XCTAssertNil(AppStoreEntry.storePageURL(from: "https://example.com/app/id1"))
		XCTAssertNil(AppStoreEntry.storePageURL(from: "http://apps.apple.com/app/id1"))
		XCTAssertNotNil(AppStoreEntry.storePageURL(from: "https://apps.apple.com/app/id1"))
	}

	func testAppStoreLookupURL() throws {
		let url = try XCTUnwrap(AppStoreUpdateCheckerOperation.lookupURL(bundleIdentifier: "com.apple.iWork.Pages", entity: "desktopSoftware", region: "TR"))
		XCTAssertEqual(url.host, "itunes.apple.com")
		XCTAssertTrue(url.absoluteString.contains("bundleId=com.apple.iWork.Pages"))
		XCTAssertTrue(url.absoluteString.contains("country=TR"))
	}

	func testBulkUpdateDoesNotLaunchExternalUpdater() {
		let appBundle = bundle(source: .vendor)
		var launches = 0
		let update = App.Update(
			app: appBundle,
			remoteVersion: Version(versionNumber: "2.0", buildNumber: nil),
			minimumOSVersion: nil,
			source: .vendor,
			date: nil,
			releaseNotes: nil,
			updateAction: .external(label: "Policy Test", block: { _ in launches += 1 })
		)

		XCTAssertTrue(update.perform(isBulkUpdate: true))
		XCTAssertEqual(launches, 0)
	}
}

final class UpdateActionRegressionTest: XCTestCase {
	private final class PendingUpdateOperation: UpdateOperation {
		override func execute() {}
	}

	private func bundle(version: String) -> App.Bundle {
		App.Bundle(
			version: Version(versionNumber: version, buildNumber: nil),
			name: "Action Test",
			bundleIdentifier: "com.example.action-test",
			fileURL: URL(fileURLWithPath: "/Applications/Action Test \(UUID().uuidString).app"),
			source: .vendor
		)
	}

	func testUpToDateUpdateIsANoOp() {
		let appBundle = bundle(version: "2.0")
		var calls = 0
		let update = App.Update(
			app: appBundle,
			remoteVersion: Version(versionNumber: "2.0", buildNumber: nil),
			minimumOSVersion: nil,
			source: .vendor,
			date: nil,
			releaseNotes: nil,
			updateAction: .builtIn { _, _ in calls += 1 }
		)

		XCTAssertFalse(update.perform())
		XCTAssertEqual(calls, 0)
	}

	func testSecondPerformWhileQueuedIsANoOp() {
		let appBundle = bundle(version: "1.0")
		let operation = PendingUpdateOperation(bundleIdentifier: appBundle.bundleIdentifier, appIdentifier: appBundle.identifier)
		defer {
			operation.cancel()
			operation.finish()
		}

		var calls = 0
		let update = App.Update(
			app: appBundle,
			remoteVersion: Version(versionNumber: "2.0", buildNumber: nil),
			minimumOSVersion: nil,
			source: .vendor,
			date: nil,
			releaseNotes: nil,
			updateAction: .builtIn { _, _ in
				calls += 1
				UpdateQueue.shared.addOperation(operation)
			}
		)

		XCTAssertTrue(update.perform())
		XCTAssertFalse(update.perform())
		XCTAssertEqual(calls, 1)
	}
}

final class BundleIdentityRegressionTest: XCTestCase {
	func testSameFileURLWithDifferentVersionsHasOneSetIdentity() {
		let url = URL(fileURLWithPath: "/Applications/Identity Test.app")
		let first = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: "Identity Test", bundleIdentifier: "com.example.identity", fileURL: url, source: .none)
		let second = App.Bundle(version: Version(versionNumber: "2.0", buildNumber: nil), name: "Identity Test", bundleIdentifier: "com.example.identity", fileURL: url, source: .none)

		XCTAssertEqual(first, second)
		XCTAssertEqual(first.hashValue, second.hashValue)
		XCTAssertEqual(Set([first, second]).count, 1)
	}
}

final class UpdateSanitizationRegressionTest: XCTestCase {
	func testSanitizedUpdateUsesRefreshedBundle() {
		let url = URL(fileURLWithPath: "/Applications/Sanitization Test.app")
		let oldBundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: "Sanitization Test", bundleIdentifier: "com.example.sanitization", fileURL: url, source: .vendor)
		let newBundle = App.Bundle(version: Version(versionNumber: "2.0", buildNumber: nil), name: "Sanitization Test", bundleIdentifier: "com.example.sanitization", fileURL: url, source: .vendor)
		let update = App.Update(
			app: oldBundle,
			remoteVersion: Version(versionNumber: "2.0", buildNumber: nil),
			minimumOSVersion: nil,
			source: .vendor,
			date: nil,
			releaseNotes: nil,
			updateAction: .external(label: "Sanitization Test", block: { _ in })
		)

		let sanitized = update.sanitized(for: newBundle)
		XCTAssertEqual(sanitized.app.version, newBundle.version)
		XCTAssertFalse(sanitized.updateAvailable)
	}
}

final class AppDataStoreRegressionTest: XCTestCase {
	func testLateResultForRemovedAppIsIgnored() {
		let store = AppDataStore()
		let appBundle = App.Bundle(
			version: Version(versionNumber: "1.0", buildNumber: nil),
			name: "Removed Test",
			bundleIdentifier: "com.example.removed",
			fileURL: URL(fileURLWithPath: "/Applications/Removed Test.app"),
			source: .vendor
		)
		_ = store.set(appBundles: [appBundle])
		_ = store.set(appBundles: [])

		let update = App.Update(
			app: appBundle,
			remoteVersion: Version(versionNumber: "2.0", buildNumber: nil),
			minimumOSVersion: nil,
			source: .vendor,
			date: nil,
			releaseNotes: nil,
			updateAction: .external(label: "Removed Test", block: { _ in })
		)
		XCTAssertNil(store.set(.success(update), for: appBundle))
	}
}

final class ReleaseNotesSecurityRegressionTest: XCTestCase {
	func testReleaseNotesURLRejectsUnsafeSchemes() {
		XCTAssertNotNil(VSCodeProduct.validatedHTTPSURL("https://cursor.com/changelog"))
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("http://example.com/changelog"), "Plain HTTP can be faked on the network")
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("file:///etc/passwd"))
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("data:text/html,<h1>test</h1>"))
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("javascript:alert(1)"))
	}

	func testGenericChangelogClassification() throws {
		XCTAssertTrue(ReleaseNotesProvider.isGenericChangelogURL(try XCTUnwrap(URL(string: "https://cursor.com/changelog"))))
		XCTAssertFalse(ReleaseNotesProvider.isGenericChangelogURL(try XCTUnwrap(URL(string: "https://cursor.com/changelog/3.32.10"))))
	}
}

final class AppVisibilityRegressionTest: XCTestCase {
	func testLimitedSupportSettingHidesInstalledAppsToo() {
		let defaults = UserDefaults.standard
		let keys = ["ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ShowIgnoredUpdatesKey"]
		let previous = keys.map { defaults.object(forKey: $0) }
		addTeardownBlock {
			for (key, value) in zip(keys, previous) {
				if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
			}
		}

		AppListSettings.shared.includeUnsupportedApps = true
		AppListSettings.shared.includeAppsWithLimitedSupport = false
		AppListSettings.shared.showInstalledUpdates = true
		AppListSettings.shared.showIgnoredUpdates = true

		let appBundle = App.Bundle(
			version: Version(versionNumber: "1.0", buildNumber: nil),
			name: "Limited Test",
			bundleIdentifier: "com.example.limited",
			fileURL: URL(fileURLWithPath: "/Applications/Limited Test.app"),
			source: .vendor
		)
		let app = App(bundle: appBundle, update: nil, isIgnored: false)
		XCTAssertFalse(app.isVisible())
	}
}

final class AppListFilterRegressionTest: XCTestCase {
	private func bundle(name: String, version: String) -> App.Bundle {
		App.Bundle(
			version: Version(versionNumber: version, buildNumber: nil),
			name: name,
			bundleIdentifier: "com.example.filter-\(UUID().uuidString)",
			fileURL: URL(fileURLWithPath: "/Applications/\(name).app"),
			source: .vendor
		)
	}

	func testScopeFiltersSeparateUpdatesFromInstalledApps() {
		let defaults = UserDefaults.standard
		let keys = ["ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ShowIgnoredUpdatesKey"]
		let previous = keys.map { defaults.object(forKey: $0) }
		addTeardownBlock {
			for (key, value) in zip(keys, previous) {
				if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
			}
		}

		AppListSettings.shared.includeUnsupportedApps = true
		AppListSettings.shared.includeAppsWithLimitedSupport = true
		AppListSettings.shared.showInstalledUpdates = true
		AppListSettings.shared.showIgnoredUpdates = true

		let updateBundle = bundle(name: "Filter Update", version: "1.0")
		let update = App.Update(
			app: updateBundle,
			remoteVersion: Version(versionNumber: "2.0", buildNumber: nil),
			minimumOSVersion: nil,
			source: .vendor,
			date: nil,
			releaseNotes: nil,
			updateAction: .builtIn { _, _ in }
		)
		let updatableApp = App(bundle: updateBundle, update: .success(update), isIgnored: false)
		let installedApp = App(bundle: bundle(name: "Filter Installed", version: "3.0"), update: nil, isIgnored: false)

		let updatesSnapshot = AppListSnapshot(withApps: [updatableApp, installedApp], filterQuery: nil, filter: .updates)
		XCTAssertEqual(updatesSnapshot.entries.compactMap { snapshot -> App? in
			if case .app(let app) = snapshot { return app }
			return nil
		}, [updatableApp])

		let installedSnapshot = AppListSnapshot(withApps: [updatableApp, installedApp], filterQuery: nil, filter: .installed)
		XCTAssertEqual(installedSnapshot.entries.compactMap { snapshot -> App? in
			if case .app(let app) = snapshot { return app }
			return nil
		}, [installedApp])

		let allSnapshot = AppListSnapshot(withApps: [updatableApp, installedApp], filterQuery: nil)
		XCTAssertEqual(allSnapshot.entries.compactMap { snapshot -> App? in
			if case .app(let app) = snapshot { return app }
			return nil
		}.count, 2)
	}
}

final class UpdateHistoryConcurrencyRegressionTest: XCTestCase {
	func testConcurrentRecordsDoNotLoseEntries() {
		let defaults = UserDefaults.standard
		let previous = defaults.dictionary(forKey: "UpdateHistoryKey")
		defer {
			if let previous { defaults.set(previous, forKey: "UpdateHistoryKey") } else { defaults.removeObject(forKey: "UpdateHistoryKey") }
		}

		let prefix = "com.example.history-\(UUID().uuidString)-"
		DispatchQueue.concurrentPerform(iterations: 50) { index in
			UpdateHistory.record(Version(versionNumber: "1.\(index)", buildNumber: nil), for: "\(prefix)\(index)")
		}

		for index in 0..<50 {
			XCTAssertNotNil(UpdateHistory.firstSeenDate(for: Version(versionNumber: "1.\(index)", buildNumber: nil), bundleIdentifier: "\(prefix)\(index)"))
		}
	}
}

final class DirectoryRegressionTest: XCTestCase {
	func testUnopenableDirectoryDoesNotCrash() {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("Missing-\(UUID().uuidString)")
		XCTAssertNoThrow(AppDirectory(url: url, updateHandler: {}))
	}
}

final class RepositoryParsingRegressionTest: XCTestCase {
	func testOneMalformedEntryDoesNotDiscardValidEntries() throws {
		let json = """
		[
			{"token":"valid","name":["Valid"],"version":"1.0","depends_on":{},"artifacts":[]},
			{"token":"broken"}
		]
		"""
		let entries = try UpdateRepository.parseEntries(from: Data(json.utf8))
		XCTAssertEqual(entries.count, 1)
		XCTAssertEqual(entries.first?.token, "valid")
	}

	func testMalformedRootIsRejected() {
		let json = "not json"
		XCTAssertThrowsError(try UpdateRepository.parseEntries(from: Data(json.utf8)))
	}
}
