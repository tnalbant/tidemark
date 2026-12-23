//
//  SelectiveUpdateTests.swift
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
	App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.selective.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/\(name).app"), source: .vendor)
}

private func id(_ name: String) -> App.Bundle.Identifier { bundle(name).identifier }

/// An app without an update, or with a built-in or external one.
private func app(_ name: String, builtIn: (() -> Void)? = nil, external: Bool = false) -> App {
	let b = bundle(name)
	var update: App.Update?
	if builtIn != nil || external {
		let action: App.Update.Action = external ? .external(label: name, block: { _ in }) : .builtIn(block: { _, _ in builtIn?() })
		update = App.Update(app: b, remoteVersion: Version(versionNumber: "2.0", buildNumber: nil), minimumOSVersion: nil, source: .vendor, date: nil, releaseNotes: nil, updateAction: action)
	}
	return App(bundle: b, update: update.map { .success($0) }, isIgnored: false)
}

@MainActor
final class SelectiveUpdateTests: XCTestCase {
	private let keys = ["SortOptionsKey", "ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey", "ShowIgnoredUpdatesKey", "ExpandedSectionsKey", "SkippedVersionsKey"]
	private var previous = [Any?]()
	private var provider = StubProvider()
	private var status = AppListModel.ScanStatus(isChecking: false, lastOutcome: nil, lastCheck: nil, summary: .neverChecked)

	override func setUp() async throws {
		previous = keys.map { UserDefaults.standard.object(forKey: $0) }
		keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
		UserDefaults.standard.set(true, forKey: "ShowUnsupportedUpdatesKey")
		UserDefaults.standard.set(true, forKey: "IncludeAppsWithLimitedSupportKey")
		UserDefaults.standard.set(true, forKey: "ShowInstalledUpdatesKey")
		UserDefaults.standard.set(1, forKey: "SortOptionsKey")
		provider = StubProvider()
	}

	override func tearDown() async throws {
		for (key, value) in zip(keys, previous) {
			if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
		}
	}

	/// A model showing the apps; the built-in ones count as updatable.
	private func makeModel(_ apps: [App]) -> AppListModel {
		provider.updatableApps = apps.filter(\.usesBuiltInUpdater)
		let model = AppListModel(provider: provider, status: { [unowned self] in self.status })
		model.receive(apps)
		return model
	}

	func testSelectionMapsToSet() {
		let model = makeModel([app("Alpha"), app("Beta")])
		model.selection = id("Alpha")
		XCTAssertEqual(model.selectedIDs, [id("Alpha")])
		XCTAssertEqual(model.selectedApp?.name, "Alpha")
		model.selectedIDs = [id("Alpha"), id("Beta")]
		XCTAssertNil(model.selection)
		XCTAssertNil(model.selectedApp)
		XCTAssertEqual(model.selectedCount, 2)
		model.selection = nil
		XCTAssertTrue(model.selectedIDs.isEmpty)
	}

	func testSelectedUpdatableAppsExcludeUnselectedNoUpdateAndExternal() {
		let model = makeModel([app("Alpha", builtIn: {}), app("Beta", builtIn: {}), app("Gamma"), app("Delta", external: true)])
		model.selectedIDs = [id("Alpha"), id("Gamma"), id("Delta")]
		XCTAssertEqual(model.selectedUpdatableApps.map(\.name), ["Alpha"])
		XCTAssertEqual(model.selectedUpdatableCount, 1)
	}

	func testCanUpdateSelected() {
		let model = makeModel([app("Alpha", builtIn: {}), app("Beta"), app("Gamma")])
		model.selectedIDs = [id("Alpha")]
		XCTAssertFalse(model.canUpdateSelected)
		model.selectedIDs = [id("Alpha"), id("Beta")]
		XCTAssertTrue(model.canUpdateSelected)
		model.selectedIDs = [id("Beta"), id("Gamma")]
		XCTAssertFalse(model.canUpdateSelected)
	}

	func testUpdateSelectedRunsOnlySelectedBuiltInUpdates() {
		var updated = [String]()
		let model = makeModel([
			app("Alpha", builtIn: { updated.append("Alpha") }),
			app("Beta", builtIn: { updated.append("Beta") }),
			app("Gamma", builtIn: { updated.append("Gamma") }),
			app("Delta", external: true),
		])
		model.selectedIDs = [id("Alpha"), id("Gamma"), id("Delta")]
		model.updateSelected()
		let expectation = XCTestExpectation(description: "updates ran")
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { expectation.fulfill() }
		wait(for: [expectation], timeout: 2)
		XCTAssertEqual(Set(updated), ["Alpha", "Gamma"])
	}

	func testRebuildDropsVanishedIdentifiers() {
		let model = makeModel([app("Alpha"), app("Beta"), app("Gamma")])
		model.selectedIDs = [id("Alpha"), id("Beta")]
		model.query = "Alp"
		XCTAssertEqual(model.selectedIDs, [id("Alpha")])
		XCTAssertEqual(model.selection, id("Alpha"))
	}

	func testMultipleSelectionIsReported() {
		let model = makeModel([app("Alpha", builtIn: {}), app("Beta"), app("Gamma")])
		var multiple = [[Int]]()
		var shown = [App?]()
		model.onMultipleSelectionChange = { multiple.append([$0, $1]) }
		model.onSelectionChange = { shown.append($0) }
		model.selectedIDs = [id("Alpha"), id("Beta")]
		XCTAssertEqual(multiple, [[2, 1]])
		model.selectedIDs = [id("Alpha"), id("Beta"), id("Gamma")]
		XCTAssertEqual(multiple, [[2, 1], [3, 1]])
		XCTAssertTrue(shown.isEmpty)
		model.selection = id("Beta")
		XCTAssertEqual(shown.count, 1)
		XCTAssertEqual(shown.last??.name, "Beta")
	}

	func testDetailModelShowsAndClearsMultipleSelection() {
		let detail = DetailModel(loader: { _, _ in })
		detail.showMultipleSelection(count: 3, updatableCount: 2)
		XCTAssertEqual(detail.multipleSelection, DetailModel.MultipleSelection(count: 3, updatableCount: 2))
		XCTAssertNil(detail.app)
		detail.show(nil)
		XCTAssertNil(detail.multipleSelection)
	}
}
