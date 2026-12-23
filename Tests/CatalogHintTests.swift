//
//  CatalogHintTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

private func makeBundle(_ name: String = "Browser", version: String = "112.0.2", build: String = "11223", identifier: String = "com.example.browser") -> App.Bundle {
	App.Bundle(version: Version(versionNumber: version, buildNumber: build), name: name, bundleIdentifier: identifier, fileURL: URL(fileURLWithPath: "/Applications/\(name).app"), source: .none)
}

private func hint(_ version: String, minimum: OperatingSystemVersion? = nil) -> CatalogHint {
	CatalogHint(token: "browser", version: VersionParser.parse(combinedVersionNumber: version), minimumOSVersion: minimum, homepage: URL(string: "https://example.com"))
}

private func makeApp(_ name: String = "Browser", version: String = "112.0.2", catalog: String?, isIgnored: Bool = false) -> App {
	App(bundle: makeBundle(name, version: version, identifier: "com.example.\(name.lowercased())"), update: .failure(catalog.map { LatestError.onlyInCatalog(hint($0)) } ?? LatestError.notManagedByHomebrew), isIgnored: isIgnored)
}

final class CatalogHintComparisonTests: XCTestCase {

	func testNewerCatalogVersionMeansOutdated() {
		XCTAssertEqual(hint("162.0.2").comparison(with: makeBundle().version), .outdated("162.0.2"))
		XCTAssertEqual(hint("4.90.0,205000").comparison(with: Version(versionNumber: "4.40.1", buildNumber: "179000")), .outdated("4.90.0"), "The second part of the cask is not shown")
	}

	func testSameOrOlderCatalogVersionMeansCurrent() {
		XCTAssertEqual(hint("112.0.2").comparison(with: makeBundle().version), .current)
		XCTAssertEqual(hint("111.0").comparison(with: makeBundle().version), .current)
		XCTAssertEqual(hint("112.0.2,9bf86f0a").comparison(with: makeBundle().version), .current)
	}

	func testVersionsThatCannotBeComparedSayNothing() {
		XCTAssertEqual(hint("latest").comparison(with: makeBundle().version), .unknown)
		XCTAssertEqual(hint("2026.1").comparison(with: Version(versionNumber: "8.5", buildNumber: nil)), .unknown)
	}

	func testVersionForANewerSystemSaysNothing() {
		let future = hint("162.0", minimum: OperatingSystemVersion(majorVersion: 99, minorVersion: 0, patchVersion: 0))
		XCTAssertEqual(future.comparison(with: makeBundle().version), .unknown)
		XCTAssertEqual(future.comparison(with: makeBundle().version, isSystemAtLeast: { _ in true }), .outdated("162.0"))
	}

	func testOnlyWebsitesAreOpened() {
		for address in ["file:///Applications/Calculator.app", "javascript:alert(1)", "ssh://example.com"] {
			XCTAssertNil(CatalogHint(token: "x", version: Version(versionNumber: "1", buildNumber: nil), homepage: URL(string: address)).homepage, address)
		}
		XCTAssertNotNil(hint("1").homepage)
	}

	/// The app can update itself. The hint must follow the version on disk.
	func testHintFollowsTheInstalledVersion() {
		let app = makeApp(catalog: "162.0.2")
		XCTAssertTrue(app.isProbablyOutdated)
		let updated = app.with(bundle: makeBundle(version: "162.0.2"))
		XCTAssertFalse(updated.isProbablyOutdated)
		XCTAssertEqual(VersionStatus.note(for: updated), NSLocalizedString("VersionCurrentInCatalog", comment: ""))
	}
}

final class CatalogHintCheckTests: XCTestCase {
	private var originalTokens: (() -> Set<String>)!
	private var originalInstalled: ((String) -> Bool)!

	override func setUp() {
		originalTokens = HomebrewCheckerOperation.installedCaskTokens
		originalInstalled = HomebrewCheckerOperation.isCaskInstalled
		HomebrewCheckerOperation.installedCaskTokens = { [] }
		HomebrewCheckerOperation.isCaskInstalled = { _ in false }
	}

	override func tearDown() {
		HomebrewCheckerOperation.installedCaskTokens = originalTokens
		HomebrewCheckerOperation.isCaskInstalled = originalInstalled
	}

	private func check(_ bundle: App.Bundle, identifiers: [String] = []) throws -> Result<App.Update, Error> {
		let quit = identifiers.map { "\"\($0)\"" }.joined(separator: ",")
		let uninstall = identifiers.isEmpty ? "" : ",{\"uninstall\":[{\"quit\":[\(quit)]}]}"
		let json = "[{\"token\":\"browser\",\"name\":[\"Browser\"],\"version\":\"162.0.2\",\"homepage\":\"https://example.com/\",\"depends_on\":{},\"artifacts\":[{\"app\":[\"Browser.app\"]}\(uninstall)]}]"
		let repository = UpdateRepository(entries: try UpdateRepository.parseEntries(from: Data(json.utf8)))
		let finished = expectation(description: "checked")
		var received: Result<App.Update, Error>?
		OperationQueue().addOperation(HomebrewCheckerOperation(with: bundle, repository: repository) { result in
			received = result
			finished.fulfill()
		})
		wait(for: [finished], timeout: 5)
		return try XCTUnwrap(received)
	}

	private func error(_ result: Result<App.Update, Error>) -> LatestError? {
		if case .failure(let error) = result { return error as? LatestError }
		return nil
	}

	/// Homebrew does not have to be installed to know what the catalog says.
	func testUnmanagedAppGetsAHintInsteadOfAnUpdate() throws {
		let result = try check(makeBundle())
		guard case .onlyInCatalog(let hint)? = error(result) else { return XCTFail("\(result)") }
		XCTAssertEqual(hint.token, "browser")
		XCTAssertEqual(hint.homepage?.host(), "example.com")
		let app = App(bundle: makeBundle(), update: result, isIgnored: false)
		XCTAssertFalse(app.updateAvailable, "A hint is never an update")
		XCTAssertFalse(app.isPendingUpdate)
		XCTAssertFalse(app.checkFailed)
		XCTAssertEqual(app.catalogVersion, "162.0.2")
	}

	func testManagedAppStillGetsTheUpdate() throws {
		HomebrewCheckerOperation.isCaskInstalled = { _ in true }
		guard case .success(let update) = try check(makeBundle()) else { return XCTFail("no update") }
		XCTAssertTrue(update.updateAvailable)
	}

	/// A cask of another developer with the same app name says nothing about this app.
	func testUncertainMatchGivesNoHint() throws {
		XCTAssertEqual(error(try check(makeBundle(identifier: "com.other.browser"), identifiers: ["com.example.browser"])), .notManagedByHomebrew)
		guard case .onlyInCatalog? = error(try check(makeBundle(), identifiers: ["com.example.browser"])) else { return XCTFail("The identifier matches") }
	}
}

@MainActor
final class CatalogHintListTests: XCTestCase {
	private final class Provider: AppProviding {
		var updatableApps: [App] = []
		var appsWithUpdates: [App] = []
		var visibleAppsWithUpdates: [App] = []
		var hiddenUpdateCount = 0
		var visibleUpdateCount = 0
		func addObserver(_ observer: NSObject, handler: @escaping ObserverHandler) {}
		func removeObserver(_ observer: NSObject) {}
		func setIgnoredState(_ ignored: Bool, for app: App) {}
	}

	private let keys = ["SortOptionsKey", "ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ShowIgnoredUpdatesKey", "ListFilterKey", "SkippedVersionsKey"]
	private var previous = [Any?]()

	override func setUp() async throws {
		previous = keys.map { UserDefaults.standard.object(forKey: $0) }
		keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
		UserDefaults.standard.set(1, forKey: "SortOptionsKey")
	}

	override func tearDown() async throws {
		for (key, value) in zip(keys, previous) {
			if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
		}
	}

	private func makeModel(_ apps: [App], summary: UpdateSummaryState = .updatesAvailable(count: 1)) -> AppListModel {
		let model = AppListModel(provider: Provider(), status: { .init(isChecking: false, lastOutcome: .success, lastCheck: nil, summary: summary) })
		model.receive(apps)
		return model
	}

	private var apps: [App] {
		[makeApp("Browser", catalog: "162.0.2"), makeApp("Current", catalog: "112.0.2"), makeApp("Unknown", catalog: nil), makeApp("Quiet", catalog: "200.0", isIgnored: true)]
	}

	func testOutdatedAppsHaveTheirOwnSection() throws {
		let model = makeModel(self.apps)
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Browser"], ["Current", "Unknown"]])
		XCTAssertFalse(model.sections[0].isUpdates, "Update All must not be offered")
		XCTAssertTrue(try XCTUnwrap(model.sections[0].rows[0].note).contains("162.0.2"))
		XCTAssertNil(model.sections[1].rows[0].note)
		XCTAssertNotNil(model.sections[1].rows[1].note, "An app nothing knows is marked as not checked")
		XCTAssertTrue(model.statusText.contains(UpdateSummaryState.outdatedText(1)), "Ignored apps do not count")
	}

	/// Whoever looks for something to update must see them, also with unsupported apps hidden.
	func testOutdatedAppsAreShownWithTheUpdates() {
		UserDefaults.standard.set(false, forKey: "ShowUnsupportedUpdatesKey")
		let model = makeModel(self.apps)
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Browser"]])
		model.filter = .updates
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Browser"]])
	}

	/// New users see every app, and what Tidemark cannot do for it.
	func testEverythingIsShownByDefault() {
		XCTAssertTrue(AppListSettings.shared.includeUnsupportedApps)
		XCTAssertTrue(AppListSettings.shared.includeAppsWithLimitedSupport)
	}

	func testUpToDateIsNotClaimedNextToOutdatedApps() {
		func state(_ outdated: Int, outcome: UpdateCheckOutcome = .success, visible: Int = 0) -> UpdateSummaryState {
			UpdateSummaryState.make(isChecking: false, lastOutcome: outcome, visibleUpdateCount: visible, hiddenUpdateCount: 0, probablyOutdatedCount: outdated)
		}
		XCTAssertEqual(state(0), .upToDate)
		XCTAssertEqual(state(3), .noUpdates(probablyOutdated: 3))
		XCTAssertFalse(state(3).isUpToDate)
		XCTAssertTrue(state(3).text.contains(UpdateSummaryState.outdatedText(3)))
		XCTAssertNil(state(3).outdatedNote(for: 3), "The state says it already")
		XCTAssertNotNil(state(3, visible: 2).outdatedNote(for: 3))
	}

	/// An app nobody knows has no release notes. That is not an error.
	func testUnknownAppShowsNoReleaseNotesError() {
		var loads = 0
		let model = DetailModel(loader: { _, _ in loads += 1 }, signatureStore: CodeSignatureStore(reader: { _ in .unsigned }))
		for app in self.apps { model.show(app) }
		XCTAssertEqual(loads, 0)
		guard case .none = model.notes else { return XCTFail("\(model.notes)") }
	}
}
