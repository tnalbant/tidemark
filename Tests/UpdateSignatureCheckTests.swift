//
//  UpdateSignatureCheckTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class UpdateSignatureCheckTests: XCTestCase {

	private var directory: URL!
	private let fileManager = FileManager.default

	override func setUpWithError() throws {
		self.directory = fileManager.temporaryDirectory.appendingPathComponent("UpdateSignatureCheckTests-\(UUID().uuidString)", isDirectory: true)
		try fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
		let directory = self.directory!
		addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
	}

	// MARK: - Helpers

	private func signed(_ team: String?, status: CodeSignatureInfo.Status = .valid, developer: String? = nil, verified: Bool = true) -> CodeSignatureInfo {
		CodeSignatureInfo(status: status, kind: .developerID, teamIdentifier: team, isTeamVerified: verified, developerName: developer)
	}

	@discardableResult
	private func makeApp(named name: String = "Fake", bundle: String = "com.example.fake", in parent: URL? = nil) throws -> URL {
		let app = (parent ?? self.directory).appendingPathComponent("\(name).app", isDirectory: true)
		let contents = app.appendingPathComponent("Contents", isDirectory: true)
		try fileManager.createDirectory(at: contents, withIntermediateDirectories: true)
		let plist: [String: Any] = ["CFBundleIdentifier": bundle, "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1", "CFBundleName": name]
		try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
		return app
	}

	private func tool(_ path: String, _ arguments: [String], in directory: URL? = nil) throws {
		let result = ProcessRunner.run(URL(fileURLWithPath: path), arguments: arguments, timeout: 120)
		XCTAssertTrue(result.succeeded, result.errorString)
	}

	/// Folders left behind by the inspector in the given working directory.
	private func leftovers(in directory: URL) -> [String] {
		((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasPrefix("TidemarkInspection-") }
	}

	private final class Recorder: @unchecked Sendable {
		var urls: [URL] = []
		func read(_ url: URL) -> CodeSignatureInfo {
			self.urls.append(url)
			return CodeSignatureInfo(status: .valid, kind: .developerID, teamIdentifier: "TEAM000001")
		}
	}

	// MARK: - evaluate

	func testSameTeamPasses() {
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: signed("AAAAAAAAAA")), .passed(teamIdentifier: "AAAAAAAAAA"))
	}

	/// Anyone can write any team into a signature. Without a certificate from Apple for that team it proves nothing.
	func testTeamWithoutProofIsBlocked() {
		let verdict = UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: signed("AAAAAAAAAA", verified: false))
		XCTAssertEqual(verdict, .candidateUnverified(installed: "AAAAAAAAAA"))
		XCTAssertFalse(verdict.allowsAutomaticInstall)
		XCTAssertTrue(verdict.blocksInstall)
	}

	func testDifferentTeamIsBlocked() {
		let verdict = UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: signed("BBBBBBBBBB", developer: "Other"))
		XCTAssertEqual(verdict, .teamChanged(installed: "AAAAAAAAAA", candidate: "BBBBBBBBBB", candidateDeveloper: "Other"))
		XCTAssertTrue(verdict.blocksInstall)
	}

	func testCandidateWithoutTeamIsBlockedAsTeamChange() {
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: signed(nil)), .teamChanged(installed: "AAAAAAAAAA", candidate: nil, candidateDeveloper: nil))
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: signed("")), .teamChanged(installed: "AAAAAAAAAA", candidate: nil, candidateDeveloper: nil))
	}

	func testUnsignedAndAdHocCandidatesAreBlocked() {
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: .unsigned), .candidateUnsigned(installed: "AAAAAAAAAA"))
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: CodeSignatureInfo(status: .adHoc)), .candidateUnsigned(installed: "AAAAAAAAAA"))
	}

	func testInvalidCandidateIsBlocked() {
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: signed("AAAAAAAAAA", status: .invalid)), .candidateInvalid(installed: "AAAAAAAAAA"))
	}

	func testInstalledWithoutTeamIsNotComparable() {
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: .unsigned, candidate: signed("BBBBBBBBBB")), .notComparable)
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: CodeSignatureInfo(status: .adHoc), candidate: .unsigned), .notComparable)
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: signed(""), candidate: signed("BBBBBBBBBB")), .notComparable)
	}

	func testInstalledValidityDoesNotMatter() {
		XCTAssertEqual(UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA", status: .invalid), candidate: signed("AAAAAAAAAA")), .passed(teamIdentifier: "AAAAAAAAAA"))
	}

	func testMissingCandidateIsUnverifiable() {
		let verdict = UpdateSignatureCheck.evaluate(installed: signed("AAAAAAAAAA"), candidate: nil)
		guard case .unverifiable = verdict else { return XCTFail("\(verdict)") }
		XCTAssertFalse(verdict.blocksInstall)
	}

	func testBlockingAndAutomaticInstallPerVerdict() {
		let blocking: [UpdateSignatureVerdict] = [.teamChanged(installed: "A", candidate: "B", candidateDeveloper: nil), .candidateUnsigned(installed: "A"), .candidateUnverified(installed: "A"), .candidateInvalid(installed: "A")]
		let open: [UpdateSignatureVerdict] = [.passed(teamIdentifier: "A"), .notComparable, .unverifiable(reason: "x")]
		for verdict in blocking {
			XCTAssertTrue(verdict.blocksInstall)
			XCTAssertFalse(verdict.allowsAutomaticInstall)
			XCTAssertNotNil(verdict.blockedMessage)
		}
		for verdict in open {
			XCTAssertFalse(verdict.blocksInstall)
			XCTAssertNil(verdict.blockedMessage)
			XCTAssertNil(verdict.blockedError(appName: "X"))
		}
		XCTAssertTrue(UpdateSignatureVerdict.passed(teamIdentifier: "A").allowsAutomaticInstall)
		XCTAssertFalse(UpdateSignatureVerdict.notComparable.allowsAutomaticInstall)
		XCTAssertFalse(UpdateSignatureVerdict.unverifiable(reason: "x").allowsAutomaticInstall)
	}

	func testMessageNamesBothDevelopers() throws {
		let message = try XCTUnwrap(UpdateSignatureVerdict.teamChanged(installed: "AAAAAAAAAA", candidate: "BBBBBBBBBB", candidateDeveloper: "Other Corp").blockedMessage)
		XCTAssertTrue(message.contains("Other Corp (BBBBBBBBBB)"))
		XCTAssertTrue(message.contains("AAAAAAAAAA"))
		let plain = try XCTUnwrap(UpdateSignatureVerdict.teamChanged(installed: "AAAAAAAAAA", candidate: "BBBBBBBBBB", candidateDeveloper: nil).blockedMessage)
		XCTAssertTrue(plain.contains("(BBBBBBBBBB)"))
	}

	// MARK: - Inspector

	func testZipIsInspected() throws {
		let source = self.directory.appendingPathComponent("zip-src", isDirectory: true)
		try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
		let app = try makeApp(in: source)
		let archive = self.directory.appendingPathComponent("update.zip")
		try tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, archive.path])
		let work = self.directory.appendingPathComponent("work", isDirectory: true)
		try fileManager.createDirectory(at: work, withIntermediateDirectories: true)

		let recorder = Recorder()
		let result = UpdateArchiveInspector.inspect(archive: archive, bundleIdentifier: "com.example.fake", workingDirectory: work, reader: recorder.read)
		XCTAssertEqual(try result.get().teamIdentifier, "TEAM000001")
		XCTAssertEqual(recorder.urls.map(\.lastPathComponent), ["Fake.app"])
		XCTAssertTrue(self.leftovers(in: work).isEmpty)
	}

	func testTarGzIsInspected() throws {
		let source = self.directory.appendingPathComponent("tar-src", isDirectory: true)
		try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
		try makeApp(in: source)
		let archive = self.directory.appendingPathComponent("update.tar.gz")
		try tool("/usr/bin/tar", ["-czf", archive.path, "-C", source.path, "Fake.app"])
		let work = self.directory.appendingPathComponent("work", isDirectory: true)
		try fileManager.createDirectory(at: work, withIntermediateDirectories: true)

		let recorder = Recorder()
		XCTAssertNoThrow(try UpdateArchiveInspector.inspect(archive: archive, bundleIdentifier: "com.example.fake", workingDirectory: work, reader: recorder.read).get())
		XCTAssertEqual(recorder.urls.map(\.lastPathComponent), ["Fake.app"])
		XCTAssertTrue(self.leftovers(in: work).isEmpty)
	}

	func testZipWithoutExtensionIsRecognized() throws {
		let source = self.directory.appendingPathComponent("noext-src", isDirectory: true)
		try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
		let app = try makeApp(in: source)
		let archive = self.directory.appendingPathComponent("download")
		try tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, archive.path])
		let recorder = Recorder()
		XCTAssertNoThrow(try UpdateArchiveInspector.inspect(archive: archive, bundleIdentifier: "com.example.fake", workingDirectory: self.directory, reader: recorder.read).get())
		XCTAssertEqual(recorder.urls.count, 1)
	}

	func testAppDirectoryIsInspectedInPlace() throws {
		let app = try makeApp()
		let recorder = Recorder()
		XCTAssertNoThrow(try UpdateArchiveInspector.inspect(archive: app, bundleIdentifier: "com.example.fake", reader: recorder.read).get())
		XCTAssertEqual(recorder.urls.map(\.standardizedFileURL), [app.standardizedFileURL])
		XCTAssertTrue(fileManager.fileExists(atPath: app.path), "The app itself must not be removed")
	}

	func testWrongBundleIdentifierIsNotFound() throws {
		let source = self.directory.appendingPathComponent("wrong-src", isDirectory: true)
		try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
		let app = try makeApp(in: source)
		let archive = self.directory.appendingPathComponent("update.zip")
		try tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, archive.path])
		let work = self.directory.appendingPathComponent("work", isDirectory: true)
		try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
		let recorder = Recorder()
		XCTAssertEqual(UpdateArchiveInspector.inspect(archive: archive, bundleIdentifier: "com.example.other", workingDirectory: work, reader: recorder.read), .failure(.appNotFound))
		XCTAssertTrue(recorder.urls.isEmpty)
		XCTAssertTrue(self.leftovers(in: work).isEmpty)
	}

	func testAppNestedTooDeepIsNotFound() throws {
		let source = self.directory.appendingPathComponent("deep-src", isDirectory: true)
		let deep = source.appendingPathComponent("a/b/c/d", isDirectory: true)
		try fileManager.createDirectory(at: deep, withIntermediateDirectories: true)
		try makeApp(in: deep)
		let archive = self.directory.appendingPathComponent("deep.zip")
		try tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", source.appendingPathComponent("a").path, archive.path])
		let work = self.directory.appendingPathComponent("work", isDirectory: true)
		try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
		XCTAssertEqual(UpdateArchiveInspector.inspect(archive: archive, bundleIdentifier: "com.example.fake", workingDirectory: work, reader: Recorder().read), .failure(.appNotFound))
		XCTAssertTrue(self.leftovers(in: work).isEmpty)
	}

	func testAppAtDepthThreeIsFound() throws {
		let root = self.directory.appendingPathComponent("depth-root", isDirectory: true)
		let nested = root.appendingPathComponent("a/b", isDirectory: true)
		try fileManager.createDirectory(at: nested, withIntermediateDirectories: true)
		let app = try makeApp(in: nested)
		XCTAssertEqual(UpdateArchiveInspector.findApp(withBundleIdentifier: "com.example.fake", in: root)?.standardizedFileURL, app.standardizedFileURL)
	}

	func testSymlinkedAppIsIgnored() throws {
		let outside = self.directory.appendingPathComponent("outside", isDirectory: true)
		try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
		let real = try makeApp(named: "Real", in: outside)
		let root = self.directory.appendingPathComponent("link-root", isDirectory: true)
		try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
		try fileManager.createSymbolicLink(at: root.appendingPathComponent("X.app"), withDestinationURL: real)
		XCTAssertNil(UpdateArchiveInspector.findApp(withBundleIdentifier: "com.example.fake", in: root))
	}

	func testShallowestMatchWins() throws {
		let root = self.directory.appendingPathComponent("shallow-root", isDirectory: true)
		let nested = root.appendingPathComponent("sub", isDirectory: true)
		try fileManager.createDirectory(at: nested, withIntermediateDirectories: true)
		try makeApp(named: "Deep", in: nested)
		let top = try makeApp(named: "Top", in: root)
		XCTAssertEqual(UpdateArchiveInspector.findApp(withBundleIdentifier: "com.example.fake", in: root)?.standardizedFileURL, top.standardizedFileURL)
	}

	func testPackageIsUnsupported() throws {
		let package = self.directory.appendingPathComponent("installer.pkg")
		try Data("x".utf8).write(to: package)
		XCTAssertEqual(UpdateArchiveInspector.inspect(archive: package, bundleIdentifier: "com.example.fake", reader: Recorder().read), .failure(.unsupportedFormat))
		let unknown = self.directory.appendingPathComponent("blob")
		try Data("not an archive".utf8).write(to: unknown)
		XCTAssertEqual(UpdateArchiveInspector.inspect(archive: unknown, bundleIdentifier: "com.example.fake", reader: Recorder().read), .failure(.unsupportedFormat))
	}

	func testCorruptZipFailsToExtract() throws {
		let archive = self.directory.appendingPathComponent("broken.zip")
		try Data("this is not a zip file".utf8).write(to: archive)
		let work = self.directory.appendingPathComponent("work", isDirectory: true)
		try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
		let result = UpdateArchiveInspector.inspect(archive: archive, bundleIdentifier: "com.example.fake", workingDirectory: work, reader: Recorder().read)
		guard case .failure(.extractionFailed) = result else { return XCTFail("\(result)") }
		XCTAssertTrue(self.leftovers(in: work).isEmpty)
	}

	func testDiskImageIsInspectedAndDetached() throws {
		let source = self.directory.appendingPathComponent("dmg-src", isDirectory: true)
		try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
		try makeApp(in: source)
		let image = self.directory.appendingPathComponent("t.dmg")
		let create = ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/hdiutil"), arguments: ["create", "-srcfolder", source.path, "-format", "UDZO", "-volname", "T", image.path], timeout: 120)
		guard create.succeeded else { throw XCTSkip("hdiutil cannot create disk images here") }
		let work = self.directory.appendingPathComponent("work", isDirectory: true)
		try fileManager.createDirectory(at: work, withIntermediateDirectories: true)

		let recorder = Recorder()
		let result = UpdateArchiveInspector.inspect(archive: image, bundleIdentifier: "com.example.fake", workingDirectory: work, reader: recorder.read)
		if case .failure(.extractionFailed) = result { throw XCTSkip("hdiutil cannot mount disk images here") }
		XCTAssertNoThrow(try result.get())
		XCTAssertEqual(recorder.urls.map(\.lastPathComponent), ["Fake.app"])
		XCTAssertTrue(self.leftovers(in: work).isEmpty)

		let info = ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/hdiutil"), arguments: ["info", "-plist"], timeout: 60)
		let listing = info.outputString
		XCTAssertFalse(listing.contains(image.lastPathComponent) && listing.contains(self.directory.lastPathComponent), "The test image is still attached")
	}

	// MARK: - ProcessRunner

	func testTimeoutKillsTheProcess() {
		let started = Date()
		let result = ProcessRunner.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], timeout: 0.5)
		XCTAssertTrue(result.timedOut)
		XCTAssertFalse(result.succeeded)
		XCTAssertLessThan(Date().timeIntervalSince(started), 10)
	}

	func testOutputIsCaptured() {
		let result = ProcessRunner.run(URL(fileURLWithPath: "/bin/echo"), arguments: ["hello"], timeout: 10)
		XCTAssertTrue(result.succeeded)
		XCTAssertEqual(result.outputString, "hello\n")
	}

	func testInputIsDelivered() {
		let result = ProcessRunner.run(URL(fileURLWithPath: "/bin/cat"), arguments: [], input: Data("Y\n".utf8), timeout: 10)
		XCTAssertTrue(result.succeeded)
		XCTAssertEqual(result.outputString, "Y\n")
	}

	func testMissingToolDoesNotCrash() {
		let result = ProcessRunner.run(URL(fileURLWithPath: "/nonexistent/tool"), arguments: [], timeout: 1)
		XCTAssertNil(result.status)
		XCTAssertFalse(result.succeeded)
	}

	// MARK: - Downloader

	func testDownloadCopiesFileAndKeepsExtension() throws {
		let source = self.directory.appendingPathComponent("payload.zip")
		try Data("payload".utf8).write(to: source)
		let done = expectation(description: "download")
		var received: Result<URL, InspectionError>?
		UpdateArchiveDownloader.download(from: source, progress: { _, _ in }, completion: { result in
			received = result
			done.fulfill()
		})
		wait(for: [done], timeout: 20)
		let file = try XCTUnwrap(received).get()
		defer { try? fileManager.removeItem(at: file.deletingLastPathComponent()) }
		XCTAssertEqual(file.pathExtension, "zip")
		XCTAssertEqual(try Data(contentsOf: file), Data("payload".utf8))
		XCTAssertTrue(fileManager.fileExists(atPath: source.path), "The source must stay")
	}

	func testDownloadRejectsOtherSchemes() throws {
		let done = expectation(description: "download")
		var received: Result<URL, InspectionError>?
		UpdateArchiveDownloader.download(from: try XCTUnwrap(URL(string: "ftp://example.test/a.zip")), progress: { _, _ in }, completion: { result in
			received = result
			done.fulfill()
		})
		wait(for: [done], timeout: 10)
		guard case .failure(.downloadFailed) = try XCTUnwrap(received) else { return XCTFail("expected a failure") }
	}

	func testCancelledDownloadReportsOnceAndLeavesNothing() throws {
		let source = self.directory.appendingPathComponent("big.zip")
		try Data(count: 1_000_000).write(to: source)
		let done = expectation(description: "download")
		let lock = NSLock()
		var calls = 0
		var received: Result<URL, InspectionError>?
		let handle = UpdateArchiveDownloader.download(from: source, progress: { _, _ in }, completion: { result in
			lock.lock(); calls += 1; received = result; lock.unlock()
			done.fulfill()
		})
		handle.cancel()
		wait(for: [done], timeout: 10)
		Thread.sleep(forTimeInterval: 0.5)
		lock.lock(); defer { lock.unlock() }
		XCTAssertEqual(calls, 1)
		guard case .failure(.downloadFailed) = try XCTUnwrap(received) else { return XCTFail("expected a failure") }
	}

	// MARK: - Update log

	func testBlockedEntryRoundTripsAndCannotBeUndone() throws {
		let log = UpdateLog(fileURL: self.directory.appendingPathComponent("log/UpdateLog.json"))
		log.recordBlocked(appURL: self.directory.appendingPathComponent("Fake.app"), appName: "Fake", bundleIdentifier: "com.example.fake", fromVersion: "1.0", toVersion: "2.0", method: .sparkle)
		let reloaded = UpdateLog(fileURL: log.fileURL)
		let entry = try XCTUnwrap(reloaded.entries.first)
		XCTAssertEqual(entry.outcome, .blocked)
		XCTAssertEqual(entry.fromVersion, "1.0")
		XCTAssertEqual(entry.toVersion, "2.0")
		XCTAssertEqual(entry.method, .sparkle)
		XCTAssertNil(entry.backupID)

		let store = AppBackupStore(rootURL: self.directory.appendingPathComponent("Backups", isDirectory: true))
		let model = MainActor.assumeIsolated { UpdateLogModel(log: reloaded, backupStore: store, isRunning: { _ in false }) }
		XCTAssertFalse(MainActor.assumeIsolated { model.canUndo(entry) })
	}

	// MARK: - Operation

	private struct Fixture {
		let operation: SparkleUpdateOperation
		let log: UpdateLog
		let store: AppBackupStore
	}

	private func makeOperation(verdict: UpdateSignatureVerdict) throws -> Fixture {
		let app = try makeApp(named: "Target", bundle: "com.example.target")
		let log = UpdateLog(fileURL: self.directory.appendingPathComponent("op-log/UpdateLog.json"))
		let store = AppBackupStore(rootURL: self.directory.appendingPathComponent("op-backups", isDirectory: true), requiredFreeSpaceMargin: 0)
		let operation = SparkleUpdateOperation(bundleIdentifier: "com.example.target", appIdentifier: app, updateLog: log, infoReader: UpdateLog.readInstalledInfo(at:), backupStore: store)
		operation.signatureCheck = { _ in verdict }
		return Fixture(operation: operation, log: log, store: store)
	}

	private func drive(_ fixture: Fixture) -> Bool {
		let replied = expectation(description: "reply")
		var install: Bool?
		fixture.operation.prepareInstallation(for: .init(archiveURL: nil, isInformationOnly: false, toVersion: "2.0")) { result in
			install = result
			replied.fulfill()
		}
		wait(for: [replied], timeout: 20)
		return install ?? false
	}

	func testBlockingVerdictDismissesAndLogsAndMakesNoBackup() throws {
		let fixture = try makeOperation(verdict: .teamChanged(installed: "AAAAAAAAAA", candidate: "BBBBBBBBBB", candidateDeveloper: nil))
		let posted = expectation(forNotification: .updateBlockedBySignature, object: nil) { notification in
			(notification.object as? UpdateBlockedNotice)?.appName == "Target"
		}
		XCTAssertFalse(self.drive(fixture))
		wait(for: [posted], timeout: 10)

		XCTAssertTrue(fixture.operation.isFinished)
		XCTAssertNotNil(fixture.operation.error as? LatestError)
		XCTAssertNil(fixture.operation.pendingBackup)
		XCTAssertEqual(fixture.operation.signatureVerdict, .teamChanged(installed: "AAAAAAAAAA", candidate: "BBBBBBBBBB", candidateDeveloper: nil))
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(entry.outcome, .blocked)
		XCTAssertEqual(entry.toVersion, "2.0")
		XCTAssertEqual(entry.fromVersion, "1.0")
		XCTAssertNil(entry.backupID)
		XCTAssertFalse(self.fileManager.fileExists(atPath: self.directory.appendingPathComponent("op-backups").path), "No backup may be made")
	}

	func testPassingVerdictPreparesBackupAndInstalls() throws {
		let fixture = try makeOperation(verdict: .passed(teamIdentifier: "AAAAAAAAAA"))
		XCTAssertTrue(self.drive(fixture))
		XCTAssertFalse(fixture.operation.isFinished)
		XCTAssertNotNil(fixture.operation.pendingBackup)
		XCTAssertTrue(fixture.log.entries.isEmpty)
	}

	func testNotComparableAndUnverifiableContinue() throws {
		for verdict in [UpdateSignatureVerdict.notComparable, .unverifiable(reason: "test")] {
			let fixture = try makeOperation(verdict: verdict)
			XCTAssertTrue(self.drive(fixture))
			XCTAssertNotNil(fixture.operation.pendingBackup)
			XCTAssertEqual(fixture.operation.signatureVerdict, verdict)
		}
	}

	// MARK: - Alerts

	@MainActor
	func testBlockedAlertsAreShownOneAfterAnother() {
		let presenter = BlockedUpdateAlertPresenter()
		var shown: [String] = []
		var completions: [() -> Void] = []
		presenter.present = { alert, completion in
			shown.append(alert.informativeText)
			completions.append(completion)
		}
		presenter.enqueue(UpdateBlockedNotice(appName: "One", message: "first"))
		presenter.enqueue(UpdateBlockedNotice(appName: "Two", message: "second"))
		XCTAssertEqual(shown, ["first"])
		completions.removeFirst()()
		XCTAssertEqual(shown, ["first", "second"])
		completions.removeFirst()()
		XCTAssertEqual(shown.count, 2)
	}

}
