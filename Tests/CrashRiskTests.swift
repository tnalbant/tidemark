//
//  CrashRiskTests.swift
//  LatestTests
//
//  Regression tests for the crash risks P1-4, P2-7 and P2-11 of the audit.
//

import os
import XCTest
@testable import Latest

/// Creates a minimal app bundle that `BundleCollector` and `Bundle(url:)` accept.
private func makeAppBundle(in directory: URL, name: String, bundleIdentifier: String, version: String) throws -> URL {
	let appURL = directory.appendingPathComponent("\(name).app", isDirectory: true)
	let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
	try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
	let info: [String: Any] = [
		"CFBundleIdentifier": bundleIdentifier,
		"CFBundleName": name,
		"CFBundleShortVersionString": version,
		"CFBundleVersion": version,
		"CFBundlePackageType": "APPL"
	]
	let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
	try data.write(to: contents.appendingPathComponent("Info.plist"))
	return appURL
}

private func makeTemporaryDirectory() throws -> URL {
	let url = FileManager.default.temporaryDirectory.appendingPathComponent("LatestTests-\(UUID().uuidString)", isDirectory: true)
	try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
	return url
}

// MARK: - Names

final class AppNameTests: XCTestCase {

	/// Apps are named like in the Finder. The name an app gives itself still finds it.
	func testNameComesFromTheFinder() throws {
		let directory = try makeTemporaryDirectory()
		addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
		let created = try makeAppBundle(in: directory, name: "Code", bundleIdentifier: "com.example.names", version: "1.0")
		try FileManager.default.moveItem(at: created, to: directory.appendingPathComponent("Visual Studio Sample.app"))
		_ = try makeAppBundle(in: directory, name: "Other", bundleIdentifier: "com.example.other", version: "1.0")

		let bundles = BundleCollector.collectBundles(at: directory)
		let bundle = try XCTUnwrap(bundles.first { $0.bundleIdentifier == "com.example.names" })
		XCTAssertEqual(bundle.name, "Visual Studio Sample")
		XCTAssertEqual(bundle.otherNames, ["Code"])
		XCTAssertEqual(bundles.first { $0.bundleIdentifier == "com.example.other" }?.otherNames, [])

		let apps = bundles.map { App(bundle: $0, update: nil, isIgnored: false) }
		for query in ["studio", "code"] {
			XCTAssertEqual(AppListSnapshot(withApps: apps, filterQuery: query).entries.compactMap { entry -> String? in
				guard case .app(let app) = entry else { return nil }
				return app.bundleIdentifier
			}, ["com.example.names"], query)
		}
	}
}

// MARK: - P1-4

final class AppDirectoryConcurrencyTest: XCTestCase {

	private var root: URL!

	override func setUpWithError() throws {
		root = try makeTemporaryDirectory()
	}

	override func tearDownWithError() throws {
		try? FileManager.default.removeItem(at: root)
	}

	func testObservesDeleteAndRenameEvents() {
		XCTAssertTrue(AppDirectory.observedEvents.contains(.write))
		XCTAssertTrue(AppDirectory.observedEvents.contains(.delete))
		XCTAssertTrue(AppDirectory.observedEvents.contains(.rename))
	}

	func testDuplicateLocationsDoNotTrap() {
		let folder = root.appendingPathComponent("Apps", isDirectory: true)
		let sameWithSlash = URL(fileURLWithPath: folder.path + "/")
		let sameWithDot = folder.appendingPathComponent(".")
		var created = 0

		let map = AppLibrary.directoryMap(for: [folder, sameWithSlash, sameWithDot, folder], existing: [:]) { url in
			created += 1
			return AppDirectory(url: url, updateHandler: {})
		}

		XCTAssertEqual(map.count, 1)
		XCTAssertEqual(created, 1)
	}

	/// Neither an app in a subfolder nor one that replaces its own contents changes the observed folder itself.
	func testEveryQueryReadsTheAppsAgain() throws {
		let nested = root.appendingPathComponent("Utilities", isDirectory: true)
		try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
		_ = try makeAppBundle(in: nested, name: "Nested", bundleIdentifier: "com.example.nested", version: "1.0")
		
		let root = self.root!
		let results = OSAllocatedUnfairLock(initialState: [[String]]())
		let library = AppLibrary(locations: { [root] }) { bundles in
			results.withLock { $0.append(bundles.compactMap { $0.version.versionNumber }) }
		}
		func waitForResult(_ count: Int) {
			let deadline = Date().addingTimeInterval(5)
			while results.withLock({ $0.count }) < count, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
		}
		
		library.startQuery()
		waitForResult(1)
		XCTAssertEqual(results.withLock { $0.last }, ["1.0"])
		
		_ = try makeAppBundle(in: nested, name: "Nested", bundleIdentifier: "com.example.nested", version: "2.0")
		library.startQuery()
		waitForResult(2)
		XCTAssertEqual(results.withLock { $0.last }, ["2.0"])
	}
	
	/// The apps of a folder the user removed from the settings leave the list right away.
	func testRemovedLocationLosesItsApps() throws {
		_ = try makeAppBundle(in: root, name: "App", bundleIdentifier: "com.example.app", version: "1.0")
		let locations = OSAllocatedUnfairLock(initialState: [root!])
		let counts = OSAllocatedUnfairLock(initialState: [Int]())
		let library = AppLibrary(locations: { locations.withLock { $0 } }) { bundles in counts.withLock { $0.append(bundles.count) } }
		func waitForResult(_ count: Int) {
			let deadline = Date().addingTimeInterval(5)
			while counts.withLock({ $0.count }) < count, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
		}
		library.startQuery()
		waitForResult(1)
		locations.withLock { $0 = [] }
		library.startQuery()
		waitForResult(2)
		XCTAssertEqual(counts.withLock { $0 }, [1, 0])
	}

	func testValidDirectoriesAreReusedAndMovedOnesReplaced() throws {
		let folder = root.appendingPathComponent("Apps", isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let key = folder.standardizedFileURL

		let first = AppLibrary.directoryMap(for: [folder], existing: [:]) { AppDirectory(url: $0, updateHandler: {}) }
		let second = AppLibrary.directoryMap(for: [folder], existing: first) { _ in
			XCTFail("A valid directory must be reused")
			return AppDirectory(url: key, updateHandler: {})
		}
		XCTAssertTrue(first[key] === second[key])

		let missing = root.appendingPathComponent("Missing", isDirectory: true)
		let invalid = AppDirectory(url: missing, updateHandler: {})
		XCTAssertFalse(invalid.isValid)
		var replaced = false
		_ = AppLibrary.directoryMap(for: [missing], existing: [missing.standardizedFileURL: invalid]) { url in
			replaced = true
			return AppDirectory(url: url, updateHandler: {})
		}
		XCTAssertTrue(replaced)
	}

	func testUnopenableDirectoryStillReportsOnce() {
		let reported = expectation(description: "handler called")
		let directory = AppDirectory(url: root.appendingPathComponent("Missing"), updateHandler: { reported.fulfill() })
		wait(for: [reported], timeout: 1)
		XCTAssertEqual(directory.bundles.count, 0)
	}

	func testConcurrentCollectionAndReadsAreSafe() throws {
		for index in 0..<5 {
			_ = try makeAppBundle(in: root, name: "App\(index)", bundleIdentifier: "com.example.app\(index)", version: "1.\(index)")
		}
		let directory = AppDirectory(url: root, updateHandler: {})
		XCTAssertEqual(directory.bundles.count, 5)

		DispatchQueue.concurrentPerform(iterations: 200) { iteration in
			if iteration.isMultiple(of: 4) {
				directory.collectBundles()
			} else {
				XCTAssertEqual(directory.bundles.count, 5)
			}
		}
	}

	func testRenamedDirectoryIsMarkedInvalid() throws {
		let folder = root.appendingPathComponent("Apps", isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		_ = try makeAppBundle(in: folder, name: "App", bundleIdentifier: "com.example.app", version: "1.0")

		let invalidated = expectation(description: "directory invalidated")
		invalidated.assertForOverFulfill = false
		var directory: AppDirectory?
		directory = AppDirectory(url: folder) {
			if directory?.isValid == false { invalidated.fulfill() }
		}
		XCTAssertEqual(directory?.bundles.count, 1)

		try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("Renamed", isDirectory: true))
		wait(for: [invalidated], timeout: 5)
		XCTAssertEqual(directory?.bundles.count, 0)
	}

	func testDirectoryIsReleasedWithoutRetainCycle() throws {
		weak var weakDirectory: AppDirectory?
		autoreleasepool {
			let directory = AppDirectory(url: root, updateHandler: {})
			weakDirectory = directory
			XCTAssertTrue(directory.isValid)
		}
		XCTAssertNil(weakDirectory)
	}

}

// MARK: - P2-7

final class SortOrderDefaultsTest: XCTestCase {

	private let key = "SortOptionsKey"
	private var previous: Any?

	override func setUp() {
		previous = UserDefaults.standard.object(forKey: key)
	}

	override func tearDown() {
		if let previous {
			UserDefaults.standard.set(previous, forKey: key)
		} else {
			UserDefaults.standard.removeObject(forKey: key)
		}
	}

	func testUnknownSortOrderFallsBackToDefault() {
		UserDefaults.standard.set(99, forKey: key)
		XCTAssertEqual(AppListSettings.shared.sortOrder, .updateDate)

		UserDefaults.standard.set(-1, forKey: key)
		XCTAssertEqual(AppListSettings.shared.sortOrder, .updateDate)
	}

	func testKnownSortOrderIsKept() {
		UserDefaults.standard.set(AppListSettings.SortOptions.name.rawValue, forKey: key)
		XCTAssertEqual(AppListSettings.shared.sortOrder, .name)
	}

}

// MARK: - P2-11

final class SparkleHostBundleTest: XCTestCase {

	private var root: URL!

	override func setUpWithError() throws {
		root = try makeTemporaryDirectory()
	}

	override func tearDownWithError() throws {
		try? FileManager.default.removeItem(at: root)
	}

	func testHostBundleIsTheCopyAtTheGivenLocation() throws {
		let identifier = "com.example.duplicate-\(UUID().uuidString)"
		let stableFolder = root.appendingPathComponent("Stable", isDirectory: true)
		let betaFolder = root.appendingPathComponent("Beta", isDirectory: true)
		try FileManager.default.createDirectory(at: stableFolder, withIntermediateDirectories: true)
		try FileManager.default.createDirectory(at: betaFolder, withIntermediateDirectories: true)
		let stable = try makeAppBundle(in: stableFolder, name: "Dup", bundleIdentifier: identifier, version: "1.0")
		let beta = try makeAppBundle(in: betaFolder, name: "Dup", bundleIdentifier: identifier, version: "2.0-beta")

		let stableBundle = try XCTUnwrap(Sparke.hostBundle(at: stable))
		let betaBundle = try XCTUnwrap(Sparke.hostBundle(at: beta))

		XCTAssertEqual(stableBundle.bundleURL.resolvingSymlinksInPath(), stable.resolvingSymlinksInPath())
		XCTAssertEqual(betaBundle.bundleURL.resolvingSymlinksInPath(), beta.resolvingSymlinksInPath())
		XCTAssertEqual(stableBundle.infoDictionary?["CFBundleShortVersionString"] as? String, "1.0")
		XCTAssertEqual(betaBundle.infoDictionary?["CFBundleShortVersionString"] as? String, "2.0-beta")
	}

	func testMissingAppHasNoHostBundle() {
		XCTAssertNil(Sparke.hostBundle(at: root.appendingPathComponent("Missing.app")))
	}

	func testStableChannelIsFollowedButBetaIsNot() {
		// OBS tags every regular release with `stable`; without it the newest release is skipped.
		XCTAssertTrue(Sparke.allowedChannels.contains("stable"))
		XCTAssertFalse(Sparke.allowedChannels.contains("beta"))
	}

}
