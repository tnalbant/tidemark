//
//  AppBackupTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

private final class LoggingOperation: UpdateOperation, @unchecked Sendable {
	override var logMethod: UpdateLogEntry.Method? { .sparkle }
}

final class AppBackupTests: XCTestCase {
	private var directory: URL!
	private var backupsURL: URL { self.directory.appendingPathComponent("Backups", isDirectory: true) }
	private var appsURL: URL { self.directory.appendingPathComponent("Apps", isDirectory: true) }
	private var trashURL: URL { self.directory.appendingPathComponent("Trash", isDirectory: true) }
	private let fileManager = FileManager.default

	override func setUpWithError() throws {
		self.directory = fileManager.temporaryDirectory.appendingPathComponent("AppBackupTests-\(UUID().uuidString)", isDirectory: true)
		try fileManager.createDirectory(at: self.appsURL, withIntermediateDirectories: true)
		try fileManager.createDirectory(at: self.trashURL, withIntermediateDirectories: true)
		let directory = self.directory!
		addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
	}

	// MARK: - Helpers

	@discardableResult
	private func makeApp(_ name: String = "Fake", bundle: String = "com.example.fake", version: String = "1.0", padding: Int = 0, in parent: URL? = nil) throws -> URL {
		let app = (parent ?? self.appsURL).appendingPathComponent("\(name).app", isDirectory: true)
		try? fileManager.removeItem(at: app)
		let contents = app.appendingPathComponent("Contents", isDirectory: true)
		try fileManager.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
		try fileManager.createDirectory(at: contents.appendingPathComponent("Frameworks/A"), withIntermediateDirectories: true)
		let plist: [String: Any] = ["CFBundleIdentifier": bundle, "CFBundleShortVersionString": version, "CFBundleVersion": version, "CFBundleName": name]
		try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
		let executable = contents.appendingPathComponent("MacOS/\(name)")
		try Data("#!/bin/sh\n".utf8).write(to: executable)
		try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
		try fileManager.createSymbolicLink(atPath: contents.appendingPathComponent("Frameworks/Current").path, withDestinationPath: "A")
		try Data("data".utf8).write(to: contents.appendingPathComponent("Frameworks/A/data.bin"))
		if padding > 0 { try Data(count: padding).write(to: contents.appendingPathComponent("Resources.bin")) }
		XCTAssertEqual(setxattr(contents.appendingPathComponent("Frameworks/A/data.bin").path, "com.example.test", "value", 5, 0, 0), 0)
		return app
	}

	private func store(maximumTotalSize: Int64 = 1 << 30, maximumAge: TimeInterval = 30 * 86_400, margin: Int64 = 0, now: @escaping () -> Date = Date.init) -> AppBackupStore {
		AppBackupStore(rootURL: self.backupsURL, maximumTotalSize: maximumTotalSize, maximumAge: maximumAge, requiredFreeSpaceMargin: margin, now: now)
	}

	@discardableResult
	private func backUp(_ store: AppBackupStore, _ app: URL, bundle: String = "com.example.fake") throws -> AppBackupStore.PendingBackup {
		let pending = try XCTUnwrap(store.prepareBackup(of: app, bundleIdentifier: bundle))
		store.commit(pending)
		return pending
	}

	private func contents(of url: URL) -> [String] {
		((try? fileManager.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
	}

	private func trash(_ url: URL) throws -> URL {
		let destination = self.trashURL.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
		try fileManager.moveItem(at: url, to: destination)
		return destination
	}

	private func version(at app: URL) -> String? { UpdateLog.readInstalledInfo(at: app)?.version.versionNumber }

	// MARK: - Creating

	func testPrepareAndCommitCreatesOneBackupThatKeepsTheBundle() throws {
		let app = try self.makeApp()
		let store = self.store()
		let pending = try self.backUp(store, app)
		let backups = store.allBackups()
		XCTAssertEqual(backups.count, 1)
		XCTAssertEqual(backups.first?.id, pending.id)
		XCTAssertEqual(backups.first?.appName, "Fake")
		XCTAssertEqual(backups.first?.versionNumber, "1.0")
		XCTAssertEqual(backups.first?.appPath, app.path)
		XCTAssertEqual(self.contents(of: self.backupsURL), [pending.id.uuidString])

		let copy = self.backupsURL.appendingPathComponent(pending.id.uuidString).appendingPathComponent("Fake.app")
		let link = copy.appendingPathComponent("Contents/Frameworks/Current")
		XCTAssertEqual(try fileManager.destinationOfSymbolicLink(atPath: link.path), "A")
		XCTAssertTrue(fileManager.isExecutableFile(atPath: copy.appendingPathComponent("Contents/MacOS/Fake").path))
		var buffer = [CChar](repeating: 0, count: 16)
		let length = getxattr(copy.appendingPathComponent("Contents/Frameworks/A/data.bin").path, "com.example.test", &buffer, 16, 0, 0)
		XCTAssertEqual(length, 5)

		let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
		let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
		let backup = try XCTUnwrap(backups.first)
		XCTAssertEqual(try decoder.decode(AppBackup.self, from: encoder.encode(backup)), backup)
		XCTAssertEqual(store.backup(id: pending.id), backup)
		XCTAssertEqual(store.backup(forBundleIdentifier: "com.example.fake"), backup)
	}

	func testSecondCommitReplacesTheFirstOfTheSameApp() throws {
		let store = self.store()
		let first = try self.backUp(store, try self.makeApp(version: "1.0"))
		let other = try self.backUp(store, try self.makeApp("Other", bundle: "com.example.other"), bundle: "com.example.other")
		let second = try self.backUp(store, try self.makeApp(version: "2.0"))
		XCTAssertNil(store.backup(id: first.id))
		XCTAssertEqual(Set(store.allBackups().map(\.id)), [second.id, other.id])
		XCTAssertEqual(self.contents(of: self.backupsURL).count, 2)
	}

	func testDiscardLeavesNothing() throws {
		let store = self.store()
		let pending = try XCTUnwrap(store.prepareBackup(of: try self.makeApp(), bundleIdentifier: "com.example.fake"))
		XCTAssertTrue(store.allBackups().isEmpty, "A pending backup is not visible")
		XCTAssertEqual(self.contents(of: self.backupsURL).count, 1)
		store.discard(pending)
		XCTAssertTrue(self.contents(of: self.backupsURL).isEmpty)
	}

	func testUnreadableAppIsNotBackedUp() {
		XCTAssertNil(self.store().prepareBackup(of: self.appsURL.appendingPathComponent("Missing.app"), bundleIdentifier: "x"))
	}

	func testNotEnoughFreeSpaceSkipsTheBackup() throws {
		let store = self.store(margin: Int64.max / 4)
		XCTAssertNil(store.prepareBackup(of: try self.makeApp(), bundleIdentifier: "com.example.fake"))
		XCTAssertTrue(self.contents(of: self.backupsURL).isEmpty)
	}

	// MARK: - Limits

	func testAppBiggerThanTheCapIsNotBackedUp() throws {
		let app = try self.makeApp(padding: 50_000)
		let size = AppBackupStore.size(of: app)
		XCTAssertGreaterThan(size, 50_000)
		XCTAssertNil(self.store(maximumTotalSize: size - 1).prepareBackup(of: app, bundleIdentifier: "com.example.fake"))
		XCTAssertNotNil(self.store(maximumTotalSize: size).prepareBackup(of: app, bundleIdentifier: "com.example.fake"))
	}

	func testOldestBackupsAreRemovedUntilUnderTheCap() throws {
		let size = AppBackupStore.size(of: try self.makeApp(padding: 50_000))
		var clock = Date()
		let store = self.store(maximumTotalSize: size * 2 + size / 2, now: { clock })
		var ids = [UUID]()
		for index in 0..<3 {
			clock = clock.addingTimeInterval(10)
			ids.append(try self.backUp(store, try self.makeApp("App\(index)", bundle: "com.example.app\(index)", padding: 50_000), bundle: "com.example.app\(index)").id)
		}
		XCTAssertEqual(Set(store.allBackups().map(\.id)), [ids[1], ids[2]])
		XCTAssertEqual(self.contents(of: self.backupsURL).count, 2)
	}

	func testPruneRemovesOldBackupsAndStaging() throws {
		let store = self.store()
		let pending = try self.backUp(store, try self.makeApp())
		store.prune()
		XCTAssertNotNil(store.backup(id: pending.id))
		store.prune(now: Date().addingTimeInterval(31 * 86_400))
		XCTAssertNil(store.backup(id: pending.id))
		XCTAssertTrue(self.contents(of: self.backupsURL).isEmpty)

		let oldStaging = self.backupsURL.appendingPathComponent(".staging-\(UUID().uuidString)")
		let freshStaging = self.backupsURL.appendingPathComponent(".staging-\(UUID().uuidString)")
		for url in [oldStaging, freshStaging] { try fileManager.createDirectory(at: url, withIntermediateDirectories: true) }
		try fileManager.setAttributes([.modificationDate: Date().addingTimeInterval(-2 * 86_400)], ofItemAtPath: oldStaging.path)
		store.prune()
		XCTAssertFalse(fileManager.fileExists(atPath: oldStaging.path))
		XCTAssertTrue(fileManager.fileExists(atPath: freshStaging.path))
		store.prune(removeAllStaging: true)
		XCTAssertFalse(fileManager.fileExists(atPath: freshStaging.path))
	}

	func testBrokenBackupsAreNotListedAndArePruned() throws {
		let store = self.store()
		let good = try self.backUp(store, try self.makeApp())
		let noJSON = self.backupsURL.appendingPathComponent(UUID().uuidString)
		try fileManager.createDirectory(at: noJSON.appendingPathComponent("Fake.app"), withIntermediateDirectories: true)
		let other = try self.backUp(store, try self.makeApp("Other", bundle: "com.example.other"), bundle: "com.example.other")
		let noApp = self.backupsURL.appendingPathComponent(other.id.uuidString)
		try fileManager.removeItem(at: noApp.appendingPathComponent("Other.app"))
		XCTAssertEqual(store.allBackups().map(\.id), [good.id])
		XCTAssertNil(store.backup(id: other.id))
		store.prune()
		XCTAssertEqual(self.contents(of: self.backupsURL), [good.id.uuidString])
	}

	// MARK: - Restoring

	private func backedUpOldVersion(_ store: AppBackupStore) throws -> (app: URL, backup: AppBackupStore.PendingBackup) {
		let app = try self.makeApp(version: "1.0")
		let pending = try self.backUp(store, app)
		try self.makeApp(version: "2.0")
		return (app, pending)
	}

	func testRestoreMovesTheCurrentAppToTheTrashAndPutsTheBackupBack() throws {
		let store = self.store()
		let (app, pending) = try self.backedUpOldVersion(store)
		var trashed = [URL]()
		let result = try store.restore(id: pending.id, isRunning: { _ in false }, trash: { trashed.append($0); return try self.trash($0) })
		XCTAssertEqual(trashed, [app])
		XCTAssertEqual(self.version(at: app), "1.0")
		XCTAssertEqual(result.restored.version.versionNumber, "1.0")
		XCTAssertEqual(result.replacedVersion?.versionNumber, "2.0")
		XCTAssertEqual(self.contents(of: self.trashURL).count, 1)
		XCTAssertEqual(self.version(at: self.trashURL.appendingPathComponent(self.contents(of: self.trashURL)[0])), "2.0")
		XCTAssertTrue(self.contents(of: self.backupsURL).isEmpty)
	}

	func testRestoreRefusesWhenTheAppIsRunning() throws {
		let store = self.store()
		let (app, pending) = try self.backedUpOldVersion(store)
		XCTAssertThrowsError(try store.restore(id: pending.id, isRunning: { _ in true }, trash: self.trash)) {
			guard case AppBackupError.appIsRunning = $0 else { return XCTFail("\($0)") }
		}
		XCTAssertEqual(self.version(at: app), "2.0")
		XCTAssertNotNil(store.backup(id: pending.id))
		XCTAssertTrue(self.contents(of: self.trashURL).isEmpty)
	}

	func testRestoreRefusesADifferentAppAtTheLocation() throws {
		let store = self.store()
		let (app, pending) = try self.backedUpOldVersion(store)
		try self.makeApp(bundle: "com.example.impostor", version: "9.0")
		XCTAssertThrowsError(try store.restore(id: pending.id, isRunning: { _ in false }, trash: self.trash)) {
			guard case AppBackupError.differentAppAtLocation = $0 else { return XCTFail("\($0)") }
		}
		XCTAssertEqual(self.version(at: app), "9.0")
		XCTAssertTrue(self.contents(of: self.trashURL).isEmpty)
		XCTAssertNotNil(store.backup(id: pending.id))
	}

	func testRestoreRefusesInvalidLocations() throws {
		let store = self.store()
		let app = try self.makeApp()
		for path in ["relative/Fake.app", "\(self.appsURL.path)/../Apps/Fake.app", "\(self.appsURL.path)/Fake"] {
			let id = UUID()
			let directory = self.backupsURL.appendingPathComponent(id.uuidString)
			try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
			try fileManager.copyItem(at: app, to: directory.appendingPathComponent("Fake.app"))
			let backup = AppBackup(id: id, bundleIdentifier: "com.example.fake", appName: "Fake", appPath: path, versionNumber: "1.0", buildNumber: "1.0", date: Date(), byteSize: 1)
			let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
			try encoder.encode(backup).write(to: directory.appendingPathComponent("Backup.json"))
			XCTAssertThrowsError(try store.restore(id: id, isRunning: { _ in false }, trash: self.trash), path) {
				guard case AppBackupError.invalidLocation = $0 else { return XCTFail("\($0)") }
			}
			XCTAssertTrue(fileManager.fileExists(atPath: directory.appendingPathComponent("Fake.app").path))
		}
		XCTAssertTrue(self.contents(of: self.trashURL).isEmpty)
		XCTAssertTrue(fileManager.fileExists(atPath: app.path))
	}

	func testRestoreOfAMissingBackupThrows() {
		XCTAssertThrowsError(try self.store().restore(id: UUID(), isRunning: { _ in false }, trash: self.trash)) {
			guard case AppBackupError.missingBackup = $0 else { return XCTFail("\($0)") }
		}
	}

	func testFailedMoveBringsTheCurrentAppBack() throws {
		let store = self.store()
		let (app, pending) = try self.backedUpOldVersion(store)
		struct Failure: Error {}
		XCTAssertThrowsError(try store.restore(id: pending.id, isRunning: { _ in false }, trash: self.trash, move: { _, _ in throw Failure() })) {
			guard case AppBackupError.restoreFailed = $0 else { return XCTFail("\($0)") }
		}
		XCTAssertEqual(self.version(at: app), "2.0")
		XCTAssertTrue(self.contents(of: self.trashURL).isEmpty)
		XCTAssertNotNil(store.backup(id: pending.id))
	}

	func testRestoreWithNothingAtTheTargetJustMovesTheBackup() throws {
		let store = self.store()
		let app = try self.makeApp(version: "1.0")
		let pending = try self.backUp(store, app)
		try fileManager.removeItem(at: app)
		let result = try store.restore(id: pending.id, isRunning: { _ in false }, trash: { url in XCTFail("Nothing to trash"); return url })
		XCTAssertNil(result.replacedVersion)
		XCTAssertEqual(self.version(at: app), "1.0")
	}

	// MARK: - Log entries

	func testOldLogEntriesDecodeAndNewFieldsRoundTrip() throws {
		let json = """
		[{"id":"\(UUID().uuidString)","date":"2026-01-01T10:00:00Z","appName":"A","bundleIdentifier":"a","appPath":"/Users/demo/A.app","fromVersion":"1","toVersion":"2","method":"sparkle"}]
		"""
		let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
		let old = try decoder.decode([UpdateLogEntry].self, from: Data(json.utf8))
		XCTAssertNil(old[0].backupID)
		XCTAssertNil(old[0].outcome)

		var entry = old[0]
		entry.backupID = UUID()
		entry.outcome = .restored
		let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
		XCTAssertEqual(try decoder.decode(UpdateLogEntry.self, from: encoder.encode(entry)), entry)
	}

	// MARK: - Update operation

	private func finishOperation(_ app: URL, store: AppBackupStore, log: UpdateLog, readsNewVersion: Bool, error: Error? = nil) throws -> LoggingOperation {
		var reads = 0
		let operation = LoggingOperation(bundleIdentifier: "com.example.fake", appIdentifier: app, updateLog: log, infoReader: { _ in
			reads += 1
			return ("Fake", Version(versionNumber: reads == 1 || !readsNewVersion ? "1.0" : "2.0", buildNumber: "1"))
		}, backupStore: store)
		operation.recordRetryDelays = [0.01]
		operation.prepareBackup()
		XCTAssertNotNil(operation.pendingBackup)
		if let error { operation.finish(with: error) } else { operation.finish() }
		operation.finish()
		return operation
	}

	private func waitUntil(_ condition: @autoclosure () -> Bool) {
		let deadline = Date().addingTimeInterval(5)
		while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
	}

	func testRecordedUpdateCommitsTheBackup() throws {
		let store = self.store()
		let log = UpdateLog(fileURL: self.directory.appendingPathComponent("Log/UpdateLog.json"))
		let app = try self.makeApp()
		let operation = try self.finishOperation(app, store: store, log: log, readsNewVersion: true)
		let id = try XCTUnwrap(operation.pendingBackup?.id ?? log.entries.first?.backupID)
		self.waitUntil(store.backup(id: id) != nil)
		XCTAssertEqual(log.entries.first?.backupID, id)
		XCTAssertNotNil(store.backup(id: id))
		XCTAssertEqual(store.allBackups().count, 1)
	}

	func testUnrecordedUpdateDiscardsTheBackup() throws {
		let store = self.store()
		let log = UpdateLog(fileURL: self.directory.appendingPathComponent("Log/UpdateLog.json"))
		_ = try self.finishOperation(try self.makeApp(), store: store, log: log, readsNewVersion: false)
		self.waitUntil(self.contents(of: self.backupsURL).isEmpty)
		XCTAssertTrue(log.entries.isEmpty)
		XCTAssertTrue(self.contents(of: self.backupsURL).isEmpty)
		XCTAssertTrue(store.allBackups().isEmpty)
	}

	func testFailedUpdateDiscardsTheBackup() throws {
		let store = self.store()
		let log = UpdateLog(fileURL: self.directory.appendingPathComponent("Log/UpdateLog.json"))
		let operation = try self.finishOperation(try self.makeApp(), store: store, log: log, readsNewVersion: true, error: NSError(domain: "test", code: 1))
		XCTAssertNil(operation.pendingBackup)
		XCTAssertTrue(self.contents(of: self.backupsURL).isEmpty)
		XCTAssertTrue(log.entries.isEmpty)
	}

	// MARK: - Undo in the model

	@MainActor func testCanUndoOnlyForTheNewestEntryWithABackup() throws {
		let store = self.store()
		let log = UpdateLog(fileURL: self.directory.appendingPathComponent("Log/UpdateLog.json"))
		let kept = try self.backUp(store, try self.makeApp())
		func entry(_ bundle: String, backup: UUID?, outcome: UpdateLogEntry.Outcome? = nil) -> UpdateLogEntry {
			UpdateLogEntry(id: UUID(), date: Date(), appName: "Fake", bundleIdentifier: bundle, appPath: "/Users/demo/Fake.app", fromVersion: "1", toVersion: "2", method: .sparkle, backupID: backup, outcome: outcome)
		}
		let older = entry("com.example.fake", backup: UUID())
		let newest = entry("com.example.fake", backup: kept.id)
		let withoutBackup = entry("com.example.nobackup", backup: UUID())
		let restored = entry("com.example.restored", backup: kept.id, outcome: .restored)
		for item in [older, newest, withoutBackup, restored] { log.append(item) }
		let model = UpdateLogModel(log: log, backupStore: store, isRunning: { _ in false })
		XCTAssertTrue(model.canUndo(newest))
		XCTAssertFalse(model.canUndo(older))
		XCTAssertFalse(model.canUndo(withoutBackup))
		XCTAssertFalse(model.canUndo(restored))
		XCTAssertFalse(model.canUndo(entry("com.example.fake", backup: nil)))
	}

	/// The detail pane offers "Undo" for the shown app, and only while the backup is there.
	@MainActor func testDetailOffersUndoForTheShownApp() throws {
		let store = self.store()
		let log = UpdateLog(fileURL: self.directory.appendingPathComponent("Log/UpdateLog.json"))
		let url = try self.makeApp()
		let kept = try self.backUp(store, url)
		log.append(UpdateLogEntry(id: UUID(), date: Date(), appName: "Fake", bundleIdentifier: "com.example.fake", appPath: url.path, fromVersion: "1", toVersion: "2", method: .sparkle, backupID: kept.id))
		func app(_ identifier: String) -> App {
			App(bundle: App.Bundle(version: Version(versionNumber: "2", buildNumber: nil), name: "Fake", bundleIdentifier: identifier, fileURL: url, source: .sparkle), update: nil, isIgnored: false)
		}
		let model = DetailModel(loader: { _, _ in }, updateLog: log, backupStore: store, signatureStore: CodeSignatureStore(reader: { _ in .unsigned }))
		XCTAssertNil(model.undoableUpdate)
		model.show(app("com.example.fake"))
		XCTAssertEqual(model.undoableUpdate?.backupID, kept.id)
		model.show(app("com.example.other"))
		XCTAssertNil(model.undoableUpdate)
		model.show(app("com.example.fake"))
		try FileManager.default.removeItem(at: self.backupsURL)
		XCTAssertNil(model.undoableUpdate, "Nothing is left to go back to")
	}
}
