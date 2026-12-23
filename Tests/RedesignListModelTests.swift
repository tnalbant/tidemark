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
	private let keys = ["SortOptionsKey", "ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ShowIgnoredUpdatesKey", "ListFilterKey", "SkippedVersionsKey"]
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

	func testFilterPersists() {
		let model = makeModel()
		model.filter = .updates
		XCTAssertEqual(AppListSettings.shared.listFilter, .updates)
		XCTAssertEqual(makeModel().filter, .updates)
	}

	func testInstalledFilterFallsBackToAllWhenHidden() {
		AppListSettings.shared.listFilter = .installed
		UserDefaults.standard.set(false, forKey: "ShowInstalledUpdatesKey")
		XCTAssertEqual(makeModel().filter, .all)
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

	/// Apps whose check failed have a section of their own. Apps without anything to check stay with the installed ones.
	func testFailedChecksHaveTheirOwnSection() throws {
		func failing(_ name: String, _ error: LatestError) -> App { App(bundle: bundle(name), update: .failure(error), isIgnored: false) }
		let model = makeModel()
		status.summary = .updatesAvailable(count: 1)
		status.lastOutcome = .partial(failedApps: 1)
		model.receive([app("Alpha", remote: "2.0"), failing("Beta", .updateInfoUnavailable), app("Gamma"), failing("Delta", .notManagedByHomebrew)])
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Alpha"], ["Beta"], ["Delta", "Gamma"]])
		XCTAssertEqual(model.sections.map(\.isFailed), [false, true, false])
		XCTAssertEqual(model.sections[1].rows.first?.errorText, LatestError.updateInfoUnavailable.localizedDescription)
		XCTAssertTrue(model.statusText.contains(UpdateSummaryState.partial(failedApps: 1).text))
		model.filter = .updates
		XCTAssertEqual(names(model), ["Alpha"])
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
		model.filter = .updates
		XCTAssertEqual(names(model), [])
		model.filter = .all
		model.unskipVersion(of: alpha)
		XCTAssertEqual(model.sections.map { $0.rows.map(\.name) }, [["Alpha"], ["Beta"]])
	}
}

@MainActor
final class RedesignSelectionTest: XCTestCase {
	private let keys = ["ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ListFilterKey", "SortOptionsKey"]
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
