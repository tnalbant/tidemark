//
//  UpdateLogTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class UpdateLogTests: XCTestCase {
	private var directory: URL!
	private var fileURL: URL { self.directory.appendingPathComponent("Nested/UpdateLog.json") }

	override func setUpWithError() throws {
		self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateLogTests-\(UUID().uuidString)", isDirectory: true)
		let directory = self.directory!
		addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
	}

	private func entry(_ name: String = "App", bundle: String = "com.example.app", to: String = "2") -> UpdateLogEntry {
		UpdateLogEntry(id: UUID(), date: Date(), appName: name, bundleIdentifier: bundle, appPath: "/Applications/\(name).app", fromVersion: "1", toVersion: to, method: .sparkle)
	}

	private func version(_ number: String) -> Version {
		Version(versionNumber: number, buildNumber: number)
	}

	/// The log names apps like the Finder, also in entries that carry the name the app gives itself.
	func testNameIsTheOneInTheFinder() {
		let entry = UpdateLogEntry(id: UUID(), date: Date(), appName: "Code", bundleIdentifier: "com.example.app", appPath: "/Users/demo/Visual Studio Code.app", fromVersion: "1", toVersion: "2", method: .sparkle)
		XCTAssertEqual(entry.displayName, "Visual Studio Code")
	}

	func testAppendReturnsNewestFirst() {
		let log = UpdateLog(fileURL: self.fileURL)
		log.append(self.entry("A"))
		log.append(self.entry("B"))
		XCTAssertEqual(log.entries.map(\.appName), ["B", "A"])
	}

	func testEntriesPersistAcrossInstances() {
		let first = self.entry("A")
		UpdateLog(fileURL: self.fileURL).append(first)
		XCTAssertEqual(UpdateLog(fileURL: self.fileURL).entries.map(\.id), [first.id])
	}

	func testLogIsCappedAndDropsTheOldest() {
		let log = UpdateLog(fileURL: self.fileURL)
		for index in 0..<(UpdateLog.maximumEntryCount + 5) {
			log.append(self.entry("App \(index)"))
		}
		XCTAssertEqual(log.entries.count, 500)
		XCTAssertEqual(log.entries.first?.appName, "App 504")
		XCTAssertEqual(log.entries.last?.appName, "App 5")
		XCTAssertEqual(UpdateLog(fileURL: self.fileURL).entries.count, 500)
	}

	func testCorruptFileStartsEmptyAndIsKept() throws {
		try FileManager.default.createDirectory(at: self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
		let garbage = Data("not json".utf8)
		try garbage.write(to: self.fileURL)
		let log = UpdateLog(fileURL: self.fileURL)
		XCTAssertTrue(log.entries.isEmpty)
		XCTAssertEqual(try Data(contentsOf: self.fileURL.appendingPathExtension("corrupt")), garbage)
		log.append(self.entry())
		XCTAssertEqual(log.entries.count, 1)
		XCTAssertEqual(try Data(contentsOf: self.fileURL.appendingPathExtension("corrupt")), garbage, "The unreadable file must stay on disk")
	}

	func testClearRemovesEverythingAlsoOnDisk() {
		let log = UpdateLog(fileURL: self.fileURL)
		log.append(self.entry())
		log.clear()
		XCTAssertTrue(log.entries.isEmpty)
		XCTAssertTrue(UpdateLog(fileURL: self.fileURL).entries.isEmpty)
	}

	func testEntriesForBundleIdentifier() {
		let log = UpdateLog(fileURL: self.fileURL)
		log.append(self.entry("A", bundle: "a", to: "2"))
		log.append(self.entry("B", bundle: "b"))
		log.append(self.entry("A", bundle: "a", to: "3"))
		XCTAssertEqual(log.entries(forBundleIdentifier: "a").map(\.toVersion), ["3", "2"])
		XCTAssertTrue(log.entries(forBundleIdentifier: "c").isEmpty)
	}

	func testVersionString() {
		XCTAssertEqual(UpdateLog.versionString(Version(versionNumber: "1.2", buildNumber: "30")), "1.2")
		XCTAssertEqual(UpdateLog.versionString(Version(versionNumber: nil, buildNumber: "30")), "30")
		XCTAssertEqual(UpdateLog.versionString(Version(versionNumber: "", buildNumber: "30")), "30")
		XCTAssertEqual(UpdateLog.versionString(Version(versionNumber: nil, buildNumber: nil)), "?")
	}

	func testInstalledInfoIsReadFromDisk() throws {
		let app = self.directory.appendingPathComponent("Sample.app", isDirectory: true)
		let contents = app.appendingPathComponent("Contents", isDirectory: true)
		try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
		func write(_ version: String) throws {
			let plist: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleVersion": "1"]
			try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
		}
		try write("1.0")
		XCTAssertEqual(UpdateLog.readInstalledInfo(at: app)?.name, "Sample")
		XCTAssertEqual(UpdateLog.readInstalledInfo(at: app)?.version.versionNumber, "1.0")
		try write("2.0")
		XCTAssertEqual(UpdateLog.readInstalledInfo(at: app)?.version.versionNumber, "2.0")
		XCTAssertNil(UpdateLog.readInstalledInfo(at: self.directory.appendingPathComponent("Missing.app")))
	}


	// MARK: - Recording

	private let appURL = URL(fileURLWithPath: "/Applications/Example.app")

	private func record(_ log: UpdateLog, reads: [UpdateLog.InstalledInfo?], delays: [TimeInterval] = [0.01, 0.01]) -> Bool {
		let lock = NSLock()
		var remaining = reads
		let reader: UpdateLog.InstalledInfoReader = { _ in
			lock.lock(); defer { lock.unlock() }
			return remaining.count > 1 ? remaining.removeFirst() : remaining.first ?? nil
		}
		let done = expectation(description: "settled")
		var recorded = false
		log.recordIfInstalled(appURL: self.appURL, bundleIdentifier: "com.example.app", method: .homebrew, before: ("Example", self.version("1")), reader: reader, retryDelays: delays) {
			recorded = $0
			done.fulfill()
		}
		wait(for: [done], timeout: 5)
		return recorded
	}

	func testChangedVersionIsRecordedImmediately() {
		let log = UpdateLog(fileURL: self.fileURL)
		XCTAssertTrue(self.record(log, reads: [("Example 2", self.version("2"))]))
		XCTAssertEqual(log.entries.count, 1)
		XCTAssertEqual(log.entries.first?.fromVersion, "1")
		XCTAssertEqual(log.entries.first?.toVersion, "2")
		XCTAssertEqual(log.entries.first?.method, .homebrew)
		XCTAssertEqual(log.entries.first?.appName, "Example 2")
		XCTAssertEqual(log.entries.first?.bundleIdentifier, "com.example.app")
	}

	func testVersionChangingOnARetryIsRecorded() {
		let log = UpdateLog(fileURL: self.fileURL)
		XCTAssertTrue(self.record(log, reads: [("Example", self.version("1")), ("Example", self.version("1")), ("Example", self.version("3"))]))
		XCTAssertEqual(log.entries.map(\.toVersion), ["3"])
	}

	func testUnchangedVersionRecordsNothing() {
		let log = UpdateLog(fileURL: self.fileURL)
		XCTAssertFalse(self.record(log, reads: [("Example", self.version("1"))]))
		XCTAssertTrue(log.entries.isEmpty)
	}

	func testUnreadableAppRecordsNothing() {
		let log = UpdateLog(fileURL: self.fileURL)
		XCTAssertFalse(self.record(log, reads: [nil]))
		XCTAssertTrue(log.entries.isEmpty)
	}

	func testSharedLogIsNotInApplicationSupportUnderTests() {
		let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!.path
		XCTAssertFalse(UpdateLog.shared.fileURL.path.hasPrefix(support))
	}

	func testOperationWithoutLogMethodRecordsNothing() {
		let log = UpdateLog(fileURL: self.fileURL)
		var reads = 0
		let operation = UpdateOperation(bundleIdentifier: "com.example.app", appIdentifier: self.appURL, updateLog: log, infoReader: { _ in
			reads += 1
			return ("Example", self.version(reads == 1 ? "1" : "2"))
		})
		operation.start()
		operation.finish()
		RunLoop.current.run(until: Date().addingTimeInterval(0.2))
		XCTAssertTrue(log.entries.isEmpty)
	}

	@MainActor func testModelRefreshesAfterAppend() {
		let log = UpdateLog(fileURL: self.fileURL)
		let model = UpdateLogModel(log: log)
		XCTAssertTrue(model.entries.isEmpty)
		log.append(self.entry())
		let refreshed = expectation(description: "refreshed")
		Task { @MainActor in
			while model.entries.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
			refreshed.fulfill()
		}
		wait(for: [refreshed], timeout: 5)
		XCTAssertEqual(model.entries.count, 1)
		model.clear()
		XCTAssertTrue(model.entries.isEmpty)
	}

	/// The overview lists what is installed now: one line per app, nothing that was undone or never installed.
	@MainActor func testRecentInstalls() {
		let log = UpdateLog(fileURL: self.fileURL)
		func add(_ name: String, to: String, outcome: UpdateLogEntry.Outcome? = nil) {
			var entry = self.entry(name, bundle: "com.example.\(name)", to: to)
			entry.outcome = outcome
			log.append(entry)
		}
		add("Undone", to: "2")
		add("Undone", to: "1", outcome: .restored)
		add("Twice", to: "2")
		add("Failed", to: "2")
		add("Never", to: "2", outcome: .blocked)
		add("Twice", to: "3")
		add("Failed", to: "3", outcome: .failed)
		let model = UpdateLogModel(log: log)
		XCTAssertEqual(model.recentInstalls(limit: 5).map { "\($0.appName) \($0.toVersion)" }, ["Twice 3", "Failed 2"])
		XCTAssertEqual(model.recentInstalls(limit: 1).map(\.appName), ["Twice"])
		XCTAssertTrue(model.recentInstalls(limit: 0).isEmpty)
	}

	func testBuildOnlyChangeIsRecordedWithBuildNumbers() {
		let old = Version(versionNumber: "1.3", buildNumber: "100")
		let new = Version(versionNumber: "1.3", buildNumber: "101")
		XCTAssertTrue(UpdateLog.didChange(from: old, to: new))
		let strings = UpdateLog.versionStrings(from: old, to: new)
		XCTAssertEqual(strings.from, "1.3 (100)")
		XCTAssertEqual(strings.to, "1.3 (101)")
	}

	func testRawVersionComparison() {
		XCTAssertTrue(UpdateLog.didChange(from: Version(versionNumber: "1.0", buildNumber: nil), to: Version(versionNumber: "1.0.0", buildNumber: nil)))
		XCTAssertFalse(UpdateLog.didChange(from: Version(versionNumber: "2.1", buildNumber: "7"), to: Version(versionNumber: "2.1", buildNumber: "7")))
		let strings = UpdateLog.versionStrings(from: Version(versionNumber: "1.2", buildNumber: "5"), to: Version(versionNumber: "1.3", buildNumber: "6"))
		XCTAssertEqual(strings.from, "1.2")
		XCTAssertEqual(strings.to, "1.3")
	}
}
