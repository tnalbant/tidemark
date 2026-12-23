//
//  RedesignListModelTests.swift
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
	App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.redesign.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/\(name).app"), source: .vendor)
}

private func app(_ name: String, remote: String? = nil) -> App {
	let b = bundle(name)
	let update = remote.map { App.Update(app: b, remoteVersion: Version(versionNumber: $0, buildNumber: nil), minimumOSVersion: nil, source: .vendor, date: nil, releaseNotes: nil, updateAction: .external(label: name, block: { _ in })) }
	return App(bundle: b, update: update.map { .success($0) }, isIgnored: false)
}

@MainActor
final class RedesignListModelTest: XCTestCase {
	private let keys = ["SortOptionsKey", "ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ShowIgnoredUpdatesKey", "ExpandedSectionsKey", "SkippedVersionsKey"]
	private var previous = [Any?]()
	private var status = AppListModel.ScanStatus(isChecking: false, lastOutcome: nil, lastCheck: nil, summary: .neverChecked)

	override func setUp() async throws {
		previous = keys.map { UserDefaults.standard.object(forKey: $0) }
		keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
		UserDefaults.standard.set(true, forKey: "ShowUnsupportedUpdatesKey")
		UserDefaults.standard.set(true, forKey: "IncludeAppsWithLimitedSupportKey")
		UserDefaults.standard.set(true, forKey: "ShowInstalledUpdatesKey")
		UserDefaults.standard.set(1, forKey: "SortOptionsKey")
	}

	override func tearDown() async throws {
		for (key, value) in zip(keys, previous) {
			if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
		}
	}

	private func makeModel() -> AppListModel {
		AppListModel(provider: StubProvider(), status: { [unowned self] in self.status })
	}

	private func names(_ model: AppListModel) -> [String] { model.sections.flatMap { $0.rows.map(\.name) } }

	func testRowChangesWhenOnlyUpdateInfoChanges() {
		let model = makeModel()
		model.receive([app("Alpha", remote: "2.0")])
		let before = model.sections
		model.receive([app("Alpha", remote: "3.0")])
		XCTAssertNotEqual(model.sections, before)
	}

	func testDetailIsRefreshedWhenACheckResultArrivesForAnUpToDateApp() {
		let model = makeModel()
		model.receive([app("Alpha")])
		model.selection = app("Alpha").identifier
		var shown = [App?]()
		model.onSelectionChange = { shown.append($0) }
		model.receive([app("Alpha", remote: "1.0")])
		XCTAssertEqual(shown.count, 1)
		XCTAssertEqual(shown.last??.remoteVersion?.versionNumber, "1.0")
	}

	func testSelectionFollowsIdentifierAcrossReorder() {
		let model = makeModel()
		model.receive([app("Alpha"), app("Beta")])
		model.selection = app("Beta").identifier
		model.receive([app("Alpha"), app("Beta", remote: "2.0")])
		XCTAssertEqual(model.selectedApp?.name, "Beta")
		XCTAssertEqual(names(model), ["Beta", "Alpha"])
		XCTAssertEqual(model.sections.first?.isUpdates, true)
	}

	func testSelectionClearsWhenAppDisappears() {
		let model = makeModel()
		model.receive([app("Alpha"), app("Beta")])
		model.selection = app("Beta").identifier
		model.query = "Alp"
		XCTAssertNil(model.selection)
		XCTAssertNil(model.selectedApp)
	}

	func testUpdatesAreAlwaysInSightAndOtherGroupsStartClosed() {
		let model = makeModel()
		for kind in AppListSnapshot.Section.Kind.allCases {
			XCTAssertEqual(model.isExpanded(kind), kind.isUpdates, kind.rawValue)
		}
		model.toggle(.install)
		XCTAssertTrue(model.isExpanded(.install), "updates cannot be hidden by accident")
	}

	func testOpenGroupsPersist() {
		let model = makeModel()
		model.toggle(.outdated)
		XCTAssertTrue(makeModel().isExpanded(.outdated))
		model.toggle(.outdated)
		XCTAssertFalse(makeModel().isExpanded(.outdated))
	}

	func testSearchLooksIntoClosedGroupsWithoutOpeningThem() {
		let model = makeModel()
		model.receive([app("Alpha")])
		XCTAssertFalse(model.isExpanded(.installed))
		model.query = "Alp"
		XCTAssertTrue(model.isExpanded(.installed))
		model.query = ""
		XCTAssertFalse(model.isExpanded(.installed))
	}

	/// A line of the overview leads to its group, also while a search hides it.
	func testRevealOpensTheGroupAndAsksToScrollToIt() {
		let model = makeModel()
		model.receive([app("Alpha"), app("Beta", remote: "2.0")])
		model.query = "Beta"
		model.reveal(.installed)
		XCTAssertEqual(model.query, "")
		XCTAssertTrue(model.isExpanded(.installed))
		let first = model.groupRequest
		XCTAssertEqual(first?.kind, .installed)
		model.reveal(.installed)
		XCTAssertTrue(model.isExpanded(.installed), "It stays open")
		XCTAssertNotEqual(model.groupRequest, first, "The list scrolls again")
	}

	func testRevealIgnoresAGroupThatIsNotThere() {
		let model = makeModel()
		model.receive([app("Alpha")])
		model.reveal(.failed)
		XCTAssertNil(model.groupRequest)
		XCTAssertFalse(model.isExpanded(.failed))
	}

	func testShowOverviewClearsTheSelection() {
		let model = makeModel()
		model.receive([app("Alpha"), app("Beta")])
		var shown = [App?]()
		model.onSelectionChange = { shown.append($0) }
		model.selection = app("Alpha").identifier
		model.showOverview()
		XCTAssertTrue(model.selectedIDs.isEmpty)
		XCTAssertEqual(shown.count, 2)
		XCTAssertNil(shown.last ?? nil)
		model.selectedIDs = [app("Alpha").identifier, app("Beta").identifier]
		model.showOverview()
		XCTAssertEqual(shown.count, 3, "Also after several apps were selected")
	}

	/// The menu bar and notifications select apps that may be in a closed group.
	func testSelectingAnAppOpensItsGroup() {
		let model = makeModel()
		model.receive([app("Alpha"), app("Beta", remote: "2.0")])
		model.select(app("Alpha").identifier)
		XCTAssertEqual(model.selectedApp?.name, "Alpha")
		XCTAssertTrue(model.isExpanded(.installed))
	}

	/// The group tells who installs an update, so every kind of update needs its own.
	func testUpdatesAreGroupedByWhoInstallsThem() {
		func update(_ name: String, _ source: App.Source, _ action: App.Update.Action) -> App {
			let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.groups.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/\(name).app"), source: source)
			return App(bundle: bundle, update: .success(App.Update(app: bundle, remoteVersion: Version(versionNumber: "2.0", buildNumber: nil), minimumOSVersion: nil, source: source, date: nil, releaseNotes: nil, updateAction: action)), isIgnored: false)
		}
		let external = App.Update.Action.external(label: "", block: { _ in })
		let model = makeModel()
		model.receive([update("Page", .github, external), update("Own", .vendor, external), update("Store", .appStore, external), update("Cask", .homebrew, .builtIn { _, _ in }), update("Feed", .sparkle, .builtIn { _, _ in })])
		XCTAssertEqual(model.sections.map(\.kind), [.install, .appStore, .inApp, .web])
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Cask", "Feed"], ["Store"], ["Own"], ["Page"]])
	}

	func testTitleNeverClaimsMoreThanTheCheckFound() {
		func titles(_ summary: UpdateSummaryState, _ count: Int = 0, checking: Bool = false, outcome: UpdateCheckOutcome? = .success, lastCheck: Date? = Date()) -> (title: String, subtitle: String) {
			AppListModel.titles(for: .init(isChecking: checking, lastOutcome: outcome, lastCheck: lastCheck, summary: summary), updateCount: count)
		}
		let upToDate = titles(.upToDate).title
		XCTAssertTrue(titles(.updatesAvailable(count: 8), 8).title.contains("8"))
		XCTAssertNotEqual(titles(.updatesAvailable(count: 1), 1).title, titles(.updatesAvailable(count: 8), 8).title)
		// Known updates stay in sight during a check, and the second line says that it runs.
		XCTAssertTrue(titles(.checking, 8, checking: true).title.contains("8"))
		XCTAssertEqual(titles(.checking, 8, checking: true).subtitle, UpdateSummaryState.checking.text)
		for other in [UpdateSummaryState.checking, .neverChecked, .noUpdates(probablyOutdated: 3), .hiddenUpdates(count: 2), .partial(failedApps: 1), .failed(failedApps: 4), .nothingToCheck] {
			XCTAssertNotEqual(titles(other).title, upToDate)
		}
		// Problems are named even if there was a check before.
		XCTAssertEqual(titles(.partial(failedApps: 1), outcome: .partial(failedApps: 1)).subtitle, UpdateSummaryState.partial(failedApps: 1).text)
		XCTAssertEqual(titles(.failed(failedApps: 4), outcome: .failed(failedApps: 4)).subtitle, UpdateSummaryState.failed(failedApps: 4).text)
	}

	func testUpToDateOnlyAfterSuccessfulCheck() {
		let model = makeModel()
		model.receive([])
		XCTAssertEqual(model.emptyState, .neverChecked)
		status.lastOutcome = .success
		model.refresh()
		XCTAssertEqual(model.emptyState, .upToDate(lastCheck: nil))
		model.receive([app("Alpha")])
		XCTAssertNil(model.emptyState)
	}

	/// Apps whose check failed have a section of their own, and so have apps without anything to check.
	func testFailedChecksHaveTheirOwnSection() throws {
		func failing(_ name: String, _ error: LatestError) -> App { App(bundle: bundle(name), update: .failure(error), isIgnored: false) }
		let model = makeModel()
		status.summary = .updatesAvailable(count: 1)
		status.lastOutcome = .partial(failedApps: 1)
		model.receive([app("Alpha", remote: "2.0"), failing("Beta", .updateInfoUnavailable), app("Gamma"), failing("Delta", .notManagedByHomebrew)])
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Alpha"], ["Beta"], ["Gamma"], ["Delta"]])
		XCTAssertEqual(model.sections.map(\.isFailed), [false, true, false, false])
		XCTAssertEqual(model.sections[1].rows.first?.errorText, LatestError.updateInfoUnavailable.localizedDescription)
		XCTAssertTrue(model.statusText.contains(UpdateSummaryState.partial(failedApps: 1).text))
	}

	/// A skipped version is no update any more, but the app stays in the list and the skip can be undone.
	func testSkippedVersionMovesToTheInstalledApps() throws {
		let model = makeModel()
		let alpha = app("Alpha", remote: "2.0")
		model.receive([alpha, app("Beta")])
		model.skipVersion(of: alpha)
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Alpha", "Beta"]])
		XCTAssertFalse(model.sections[0].isUpdates)
		let row = try XCTUnwrap(model.sections[0].rows.first)
		XCTAssertFalse(row.updateAvailable)
		XCTAssertEqual(row.version, "1.0")
		XCTAssertEqual(row.note?.contains("2.0"), true)
		model.unskipVersion(of: alpha)
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Alpha"], ["Beta"]])
	}
}

@MainActor
final class RedesignSelectionTest: XCTestCase {
	private let keys = ["ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ExpandedSectionsKey", "SortOptionsKey"]
	private var previous = [Any?]()

	override func setUp() async throws {
		previous = keys.map { UserDefaults.standard.object(forKey: $0) }
		keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
		UserDefaults.standard.set(true, forKey: "ShowUnsupportedUpdatesKey")
		UserDefaults.standard.set(true, forKey: "IncludeAppsWithLimitedSupportKey")
		UserDefaults.standard.set(true, forKey: "ShowInstalledUpdatesKey")
		UserDefaults.standard.set(1, forKey: "SortOptionsKey")
	}

	override func tearDown() async throws {
		for (key, value) in zip(keys, previous) {
			if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
		}
	}

	private func makeModel() -> AppListModel {
		AppListModel(provider: StubProvider(), status: { .init(isChecking: false, lastOutcome: nil, lastCheck: nil, summary: .neverChecked) })
	}

	func testSelectionChangeIsReportedWhenSelectedAppChanges() {
		let model = makeModel()
		var reported = [String?]()
		model.receive([app("Alpha", remote: "2.0")])
		model.onSelectionChange = { reported.append($0.map { $0.name + ($0.remoteVersion?.versionNumber ?? "") }) }
		model.select(app("Alpha").identifier)
		model.receive([app("Alpha", remote: "2.0")])
		model.receive([app("Alpha", remote: "3.0")])
		model.receive([])
		XCTAssertEqual(reported, ["Alpha2.0", "Alpha3.0", nil])
	}

	func testSelectingAnUnlistedAppDoesNothing() {
		let model = makeModel()
		model.receive([app("Alpha")])
		model.select(app("Ghost").identifier)
		XCTAssertNil(model.selection)
	}
}
