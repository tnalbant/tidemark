//
//  AutoInstallTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class AutoInstallTests: XCTestCase {

	private let fileManager = FileManager.default
	private var directory: URL!
	private var suiteName: String!
	private var defaults: UserDefaults!

	override func setUpWithError() throws {
		self.directory = fileManager.temporaryDirectory.appendingPathComponent("AutoInstallTests-\(UUID().uuidString)", isDirectory: true)
		try fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
		self.suiteName = "AutoInstallTests.\(UUID().uuidString)"
		self.defaults = UserDefaults(suiteName: self.suiteName)
		AutoInstallSettings.defaults = self.defaults
	}

	override func tearDown() {
		AutoInstallSettings.defaults = .standard
		self.defaults.removePersistentDomain(forName: self.suiteName)
		try? fileManager.removeItem(at: self.directory)
		super.tearDown()
	}

	// MARK: - Helpers

	private func makeApp(named name: String = "Target", bundle: String = "com.example.target") throws -> URL {
		let app = self.directory.appendingPathComponent("\(name).app", isDirectory: true)
		let contents = app.appendingPathComponent("Contents", isDirectory: true)
		try fileManager.createDirectory(at: contents, withIntermediateDirectories: true)
		let plist: [String: Any] = ["CFBundleIdentifier": bundle, "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1", "CFBundleName": name]
		try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
		return app
	}

	private func store(failing: Bool = false) -> AppBackupStore {
		AppBackupStore(rootURL: self.directory.appendingPathComponent("backups", isDirectory: true), maximumTotalSize: failing ? 1 : AppBackupStore.maximumTotalSize, requiredFreeSpaceMargin: 0)
	}

	private func log() -> UpdateLog {
		UpdateLog(fileURL: self.directory.appendingPathComponent("log/UpdateLog.json"))
	}

	private func signature(_ team: String?, status: CodeSignatureInfo.Status = .valid) -> CodeSignatureInfo {
		CodeSignatureInfo(status: status, kind: .developerID, teamIdentifier: team, isTeamVerified: true, developerName: nil)
	}

	/// An app with a pending update from the given source.
	private func app(_ id: String, source: App.Source = .sparkle, action: App.Update.Action? = nil, remote: String = "2.0") -> App {
		let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: id, bundleIdentifier: "com.example.autoinstall.\(id)", fileURL: URL(fileURLWithPath: "/Applications/AutoInstall-\(id).app"), source: source, architecture: .unknown)
		let update = App.Update(app: bundle, remoteVersion: Version(versionNumber: remote, buildNumber: nil), minimumOSVersion: nil, source: source, date: nil, releaseNotes: nil, updateAction: action ?? .builtIn(block: { _, _ in }))
		return App(bundle: bundle, update: .success(update), isIgnored: false)
	}

	// MARK: - Settings

	func testIsOffByDefaultAndSwitchesPerApp() {
		XCTAssertFalse(AutoInstallSettings.isEnabled(for: "com.example.a"))
		XCTAssertEqual(AutoInstallSettings.chosenCount, 0)

		AutoInstallSettings.setEnabled(true, for: "com.example.a")
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.a"))
		XCTAssertFalse(AutoInstallSettings.isEnabled(for: "com.example.b"))
		XCTAssertEqual(AutoInstallSettings.chosenCount, 1)

		AutoInstallSettings.setEnabled(false, for: "com.example.a")
		XCTAssertFalse(AutoInstallSettings.isEnabled(for: "com.example.a"))
		XCTAssertEqual(AutoInstallSettings.chosenCount, 0)
	}

	func testAttemptsAreStoredPerVersionAndClearedWhenSwitchedOff() {
		let first = AutoInstallSettings.versionKey(for: Version(versionNumber: "2.0", buildNumber: "20"))
		let second = AutoInstallSettings.versionKey(for: Version(versionNumber: "2.1", buildNumber: "21"))
		XCTAssertNotEqual(first, second)

		AutoInstallSettings.setEnabled(true, for: "com.example.a")
		XCTAssertFalse(AutoInstallSettings.hasAttempted("com.example.a", versionKey: first))
		AutoInstallSettings.recordAttempt("com.example.a", versionKey: first)
		XCTAssertTrue(AutoInstallSettings.hasAttempted("com.example.a", versionKey: first))
		XCTAssertFalse(AutoInstallSettings.hasAttempted("com.example.a", versionKey: second), "A newer version is tried again")
		XCTAssertFalse(AutoInstallSettings.hasAttempted("com.example.b", versionKey: first))

		AutoInstallSettings.setEnabled(false, for: "com.example.a")
		XCTAssertFalse(AutoInstallSettings.hasAttempted("com.example.a", versionKey: first))
	}

	func testSeparateSuitesDoNotLeak() {
		AutoInstallSettings.setEnabled(true, for: "com.example.a")
		let otherName = "AutoInstallTests.other.\(UUID().uuidString)"
		let other = UserDefaults(suiteName: otherName)!
		defer { other.removePersistentDomain(forName: otherName) }
		AutoInstallSettings.defaults = other
		XCTAssertFalse(AutoInstallSettings.isEnabled(for: "com.example.a"))
		AutoInstallSettings.defaults = self.defaults
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.a"))
	}

	// MARK: - Scope

	func testScopeIsOffByDefaultAndChosenWhenAppsWereChosenBefore() {
		XCTAssertEqual(AutoInstallSettings.mode, .off)
		// Someone who chose apps before the scope existed keeps them.
		self.defaults.set(["com.example.a"], forKey: "AutoInstallBundleIdentifiersKey")
		XCTAssertEqual(AutoInstallSettings.mode, .chosen)
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.a"))
	}

	func testDroppingTheLastChosenAppKeepsTheScope() {
		AutoInstallSettings.setEnabled(true, for: "com.example.a")
		AutoInstallSettings.setEnabled(false, for: "com.example.a")
		XCTAssertEqual(AutoInstallSettings.mode, .chosen, "The scope does not turn off by itself")
	}

	func testOffDisablesEveryAppButRemembersTheChoice() {
		AutoInstallSettings.setEnabled(true, for: "com.example.a")
		AutoInstallSettings.mode = .off
		XCTAssertFalse(AutoInstallSettings.isEnabled(for: "com.example.a"))
		XCTAssertEqual(AutoInstallSettings.chosenCount, 1)
		AutoInstallSettings.mode = .chosen
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.a"))
	}

	func testAllEnablesEveryAppExceptTheOnesLeftOut() {
		AutoInstallSettings.setEnabled(true, for: "com.example.chosen")
		AutoInstallSettings.mode = .all
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.a"))
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.b"))

		AutoInstallSettings.setEnabled(false, for: "com.example.a")
		XCTAssertFalse(AutoInstallSettings.isEnabled(for: "com.example.a"))
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.b"))
		XCTAssertEqual(AutoInstallSettings.excludedCount, 1)
		XCTAssertEqual(AutoInstallSettings.chosenCount, 1, "Leaving an app out does not touch the chosen apps")

		AutoInstallSettings.setEnabled(true, for: "com.example.a")
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.a"))
		XCTAssertEqual(AutoInstallSettings.excludedCount, 0)

		// Leaving out applies only while every app is updated.
		AutoInstallSettings.setEnabled(false, for: "com.example.a")
		AutoInstallSettings.mode = .chosen
		XCTAssertFalse(AutoInstallSettings.isEnabled(for: "com.example.a"))
		XCTAssertTrue(AutoInstallSettings.isEnabled(for: "com.example.chosen"))
	}

	func testLeavingAnAppOutForgetsItsAttempt() {
		AutoInstallSettings.mode = .all
		let key = AutoInstallSettings.versionKey(for: Version(versionNumber: "2.0", buildNumber: nil))
		AutoInstallSettings.recordAttempt("com.example.a", versionKey: key)
		AutoInstallSettings.setEnabled(false, for: "com.example.a")
		XCTAssertFalse(AutoInstallSettings.hasAttempted("com.example.a", versionKey: key))
	}

	func testScopeChangesAreAnnounced() {
		let expectation = self.expectation(forNotification: .autoInstallSettingsDidChange, object: nil)
		AutoInstallSettings.mode = .all
		self.wait(for: [expectation], timeout: 1)
	}

	@MainActor
	func testAllScopeStartsEligibleUpdatesWithoutChoosingThem() {
		AutoInstallSettings.mode = .all
		let sparkle = self.app("sparkle")
		let excluded = self.app("excluded")
		let store = self.app("store", source: .appStore, action: .external(label: "App Store", block: { _ in }))
		AutoInstallSettings.setEnabled(false, for: excluded.bundleIdentifier)
		var started = [String]()
		let installer = AutoInstaller(apps: { [sparkle, excluded, store] }, quietHours: { nil }, isRunning: { _ in false }, startUpdate: { app, _ in started.append(app.bundleIdentifier) })
		installer.evaluate()
		XCTAssertEqual(started, [sparkle.bundleIdentifier])
	}

	// MARK: - Decision

	func testEveryBlockerAloneStopsTheInstall() {
		func decide(enabled: Bool = true, pending: Bool = true, eligible: Bool = true, running: Bool = false, updating: Bool = false, attempted: Bool = false, quiet: Bool = false) -> Bool {
			AutoInstaller.shouldAutoInstall(isEnabled: enabled, isPendingUpdate: pending, isEligibleSource: eligible, isRunning: running, isUpdating: updating, alreadyAttempted: attempted, inQuietHours: quiet)
		}
		XCTAssertTrue(decide())
		XCTAssertFalse(decide(enabled: false))
		XCTAssertFalse(decide(pending: false))
		XCTAssertFalse(decide(eligible: false))
		XCTAssertFalse(decide(running: true))
		XCTAssertFalse(decide(updating: true))
		XCTAssertFalse(decide(attempted: true))
		XCTAssertFalse(decide(quiet: true))
	}

	func testEligibleSources() {
		XCTAssertTrue(AutoInstaller.isEligibleSource(app("sparkle", source: .sparkle)))
		XCTAssertTrue(AutoInstaller.isEligibleSource(app("brew", source: .homebrew)))
		XCTAssertFalse(AutoInstaller.isEligibleSource(app("brewext", source: .homebrew, action: .external(label: "Open", block: { _ in }))))
		XCTAssertFalse(AutoInstaller.isEligibleSource(app("store", source: .appStore, action: .external(label: "App Store", block: { _ in }))))
		XCTAssertFalse(AutoInstaller.isEligibleSource(app("vendor", source: .vendor)))
		let none = App(bundle: App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: "None", bundleIdentifier: "com.example.autoinstall.none", fileURL: URL(fileURLWithPath: "/Applications/AutoInstall-None.app"), source: .none, architecture: .unknown), update: nil, isIgnored: false)
		XCTAssertFalse(AutoInstaller.isEligibleSource(none))
	}

	// MARK: - Quiet hours

	private var utc: Calendar {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(identifier: "UTC")!
		return calendar
	}

	private func date(hour: Int) -> Date {
		utc.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: hour))!
	}

	@MainActor
	private func installer(now: Date, quiet: QuietHours?, apps: [App], started: @escaping (App, UpdateOperation.Options) -> Void, timers: @escaping (Date) -> Void = { _ in }, running: Set<String> = []) -> AutoInstaller {
		AutoInstaller(apps: { apps }, now: { now }, calendar: self.utc, quietHours: { quiet }, isRunning: { running.contains($0.bundleIdentifier) }, startUpdate: started, makeTimer: { date, _ in timers(date); return nil })
	}

	@MainActor
	func testQuietHoursStartNothingAndArmTheTimer() {
		let target = app("quiet")
		AutoInstallSettings.setEnabled(true, for: target.bundleIdentifier)
		var started = [String]()
		var armed = [Date]()
		let installer = self.installer(now: date(hour: 23), quiet: QuietHours(start: 22, end: 8), apps: [target], started: { app, _ in started.append(app.bundleIdentifier) }, timers: { armed.append($0) })
		installer.evaluate()

		XCTAssertTrue(started.isEmpty)
		let expected = utc.date(from: DateComponents(year: 2026, month: 1, day: 11, hour: 8))!.addingTimeInterval(5)
		XCTAssertEqual(armed, [expected])
		XCTAssertEqual(installer.quietTimerDate, expected)
		XCTAssertFalse(AutoInstallSettings.hasAttempted(target.bundleIdentifier, versionKey: AutoInstallSettings.versionKey(for: target.remoteVersion)), "Nothing was tried")
	}

	@MainActor
	func testOutsideQuietHoursStartsAutomaticUpdateOnce() {
		let target = app("loud")
		let other = app("off")
		AutoInstallSettings.setEnabled(true, for: target.bundleIdentifier)
		var started = [(String, UpdateOperation.Options)]()
		let installer = self.installer(now: date(hour: 12), quiet: QuietHours(start: 22, end: 8), apps: [target, other], started: { started.append(($0.bundleIdentifier, $1)) })
		installer.evaluate()
		installer.evaluate()

		XCTAssertEqual(started.map(\.0), [target.bundleIdentifier], "Only the enabled app, and the same version only once")
		XCTAssertEqual(started.first?.1.isAutomatic, true)
		XCTAssertEqual(started.first?.1.toVersion, "2.0")
		XCTAssertNil(installer.quietTimerDate)
	}

	/// A lost connection must not cost the update, and a real problem must not be repeated forever.
	func testFailedVersionIsTriedAgainAFewTimesWithPauses() {
		let start = Date(timeIntervalSinceReferenceDate: 0), hour: TimeInterval = 3600
		func may(_ offset: TimeInterval, _ key: String = "2.0|") -> Bool { AutoInstallSettings.mayAttempt("com.a", versionKey: key, now: start.addingTimeInterval(offset)) }
		XCTAssertTrue(may(0))
		AutoInstallSettings.recordAttempt("com.a", versionKey: "2.0|", now: start)
		XCTAssertFalse(may(hour - 1))
		XCTAssertTrue(may(hour))
		AutoInstallSettings.recordAttempt("com.a", versionKey: "2.0|", now: start.addingTimeInterval(hour))
		XCTAssertFalse(may(2 * hour))
		XCTAssertTrue(may(3 * hour))
		AutoInstallSettings.recordAttempt("com.a", versionKey: "2.0|", now: start.addingTimeInterval(3 * hour))
		XCTAssertFalse(may(1000 * hour), "Three attempts are enough")
		XCTAssertTrue(may(0, "3.0|"), "A new version is a new chance")

		AutoInstallSettings.recordAttempt("com.a", versionKey: "3.0|", now: start)
		AutoInstallSettings.giveUp(on: "com.a")
		XCTAssertFalse(may(1000 * hour, "3.0|"), "A blocked version stays blocked")
	}

	@MainActor
	func testRunningAppIsLeftAloneAndTriedAgainAfterTheNextCheck() {
		let target = app("running")
		AutoInstallSettings.setEnabled(true, for: target.bundleIdentifier)
		var started = [String]()
		let closed = self.installer(now: date(hour: 12), quiet: nil, apps: [target], started: { app, _ in started.append(app.bundleIdentifier) }, running: [target.bundleIdentifier])
		closed.evaluate()
		XCTAssertTrue(started.isEmpty)
		XCTAssertFalse(AutoInstallSettings.hasAttempted(target.bundleIdentifier, versionKey: AutoInstallSettings.versionKey(for: target.remoteVersion)))

		let quit = self.installer(now: date(hour: 12), quiet: nil, apps: [target], started: { app, _ in started.append(app.bundleIdentifier) })
		quit.evaluate()
		XCTAssertEqual(started, [target.bundleIdentifier])
	}

	// MARK: - Sparkle

	private struct Fixture {
		let operation: SparkleUpdateOperation
		let log: UpdateLog
	}

	private func sparkleOperation(verdict: UpdateSignatureVerdict, automatic: Bool, failingBackup: Bool = false) throws -> Fixture {
		let app = try makeApp()
		let log = self.log()
		let operation = SparkleUpdateOperation(bundleIdentifier: "com.example.target", appIdentifier: app, updateLog: log, infoReader: UpdateLog.readInstalledInfo(at:), backupStore: self.store(failing: failingBackup), options: .init(isAutomatic: automatic))
		operation.signatureCheck = { _ in verdict }
		return Fixture(operation: operation, log: log)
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

	func testAutomaticSparkleInstallsWhenPassedAndBackedUp() throws {
		let fixture = try sparkleOperation(verdict: .passed(teamIdentifier: "AAAAAAAAAA"), automatic: true)
		XCTAssertTrue(self.drive(fixture))
		XCTAssertNotNil(fixture.operation.pendingBackup)
		XCTAssertFalse(fixture.operation.isFinished)
		XCTAssertTrue(fixture.log.entries.isEmpty)
	}

	func testAutomaticSparkleSkipsWhenTheDeveloperCannotBeVerified() throws {
		for (index, verdict) in [UpdateSignatureVerdict.notComparable, .unverifiable(reason: "test")].enumerated() {
			// Both operations share one log, so the entries add up.
			let fixture = try sparkleOperation(verdict: verdict, automatic: true)
			XCTAssertFalse(self.drive(fixture))
			XCTAssertTrue(fixture.operation.isFinished)
			XCTAssertNotNil(fixture.operation.error)
			XCTAssertNil(fixture.operation.pendingBackup)
			let entry = try XCTUnwrap(fixture.log.entries.first)
			XCTAssertEqual(entry.outcome, .skippedUnverified)
			XCTAssertEqual(entry.isAutomatic, true)
			XCTAssertEqual(entry.fromVersion, "1.0")
			XCTAssertEqual(entry.toVersion, "2.0")
			XCTAssertEqual(fixture.log.entries.count, index + 1, "The failure is not logged a second time")
		}
	}

	func testAutomaticSparkleBlocksWithoutAlert() throws {
		let fixture = try sparkleOperation(verdict: .teamChanged(installed: "AAAAAAAAAA", candidate: "BBBBBBBBBB", candidateDeveloper: nil), automatic: true)
		let alert = expectation(forNotification: .updateBlockedBySignature, object: nil)
		alert.isInverted = true
		XCTAssertFalse(self.drive(fixture))
		wait(for: [alert], timeout: 0.5)

		XCTAssertTrue(fixture.operation.isFinished)
		XCTAssertNotNil(fixture.operation.error as? LatestError)
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(entry.outcome, .blocked)
		XCTAssertEqual(entry.isAutomatic, true)
		XCTAssertEqual(fixture.log.entries.count, 1)
	}

	func testAutomaticSparkleSkipsWithoutBackup() throws {
		let fixture = try sparkleOperation(verdict: .passed(teamIdentifier: "AAAAAAAAAA"), automatic: true, failingBackup: true)
		XCTAssertFalse(self.drive(fixture))
		XCTAssertTrue(fixture.operation.isFinished)
		XCTAssertNotNil(fixture.operation.error)
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(entry.outcome, .skippedNoBackup)
		XCTAssertEqual(entry.isAutomatic, true)
		XCTAssertEqual(fixture.log.entries.count, 1)
	}

	func testManualSparkleKeepsTheEarlierBehavior() throws {
		// Unverifiable and a failed backup do not stop a manual update.
		let fixture = try sparkleOperation(verdict: .unverifiable(reason: "test"), automatic: false, failingBackup: true)
		XCTAssertTrue(self.drive(fixture))
		XCTAssertFalse(fixture.operation.isFinished)
		XCTAssertTrue(fixture.log.entries.isEmpty)

		// A blocking verdict still shows the alert and is logged as before, not as automatic.
		let blocked = try sparkleOperation(verdict: .candidateInvalid(installed: "AAAAAAAAAA"), automatic: false)
		let alert = expectation(forNotification: .updateBlockedBySignature, object: nil)
		XCTAssertFalse(self.drive(blocked))
		wait(for: [alert], timeout: 10)
		let entry = try XCTUnwrap(blocked.log.entries.first)
		XCTAssertEqual(entry.outcome, .blocked)
		XCTAssertNil(entry.isAutomatic)
	}

	// MARK: - Homebrew

	private struct BrewFixture {
		let operation: HomebrewUpdateOperation
		let log: UpdateLog
		let store: AppBackupStore
		let calls: () -> [String]
		let app: URL
	}

	/// A fake `brew` that records its arguments, and fails the `fetch` command when asked to.
	private func homebrew(automatic: Bool, fetchFails: Bool = false, candidate: CodeSignatureInfo?, installed: CodeSignatureInfo? = nil, failingBackup: Bool = false, cacheExists: Bool = true) throws -> BrewFixture {
		let app = try makeApp()
		let download = self.directory.appendingPathComponent("download.zip")
		if cacheExists { try Data("x".utf8).write(to: download) }
		let calls = self.directory.appendingPathComponent("brew-calls.txt")
		let plist = app.appendingPathComponent("Contents/Info.plist").path
		let script = """
		#!/bin/sh
		echo "$@" >> '\(calls.path)'
		case "$1" in
		fetch) \(fetchFails ? "echo 'download failed' ; exit 1" : "exit 0") ;;
		--cache) echo '\(download.path)' ; exit 0 ;;
		upgrade) sed -i '' 's|<string>1.0</string>|<string>2.0</string>|' '\(plist)' ; exit 0 ;;
		esac
		exit 0

		"""
		let brew = self.directory.appendingPathComponent("brew")
		try Data(script.utf8).write(to: brew)
		try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)

		let log = self.log()
		let store = self.store(failing: failingBackup)
		let team = self.signature("AAAAAAAAAA")
		let operation = HomebrewUpdateOperation(
			bundleIdentifier: "com.example.target", appIdentifier: app, caskToken: "target", timeout: 30,
			options: .init(isAutomatic: automatic, toVersion: "2.0"), updateLog: log, infoReader: UpdateLog.readInstalledInfo(at:), backupStore: store,
			archiveInspector: { _, _ in candidate.map { .success($0) } ?? .failure(.unsupportedFormat) },
			installedSignatureReader: { _ in installed ?? team },
			brewResolver: { _ in brew }
		)
		operation.recordRetryDelays = []
		return BrewFixture(operation: operation, log: log, store: store, calls: {
			((try? String(contentsOf: calls, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
		}, app: app)
	}

	func testAutomaticHomebrewFetchesVerifiesBacksUpAndUpgrades() throws {
		let fixture = try homebrew(automatic: true, candidate: signature("AAAAAAAAAA"))
		fixture.operation.start()

		XCTAssertTrue(fixture.operation.isFinished)
		XCTAssertNil(fixture.operation.error)
		XCTAssertEqual(fixture.calls(), ["fetch --cask target", "--cache --cask target", "upgrade --cask --greedy target"])
		XCTAssertEqual(fixture.operation.signatureVerdict, .passed(teamIdentifier: "AAAAAAAAAA"))

		// The success entry is marked automatic and keeps its backup, so it can be undone.
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertNil(entry.outcome)
		XCTAssertEqual(entry.isAutomatic, true)
		XCTAssertEqual(entry.fromVersion, "1.0")
		XCTAssertEqual(entry.toVersion, "2.0")
		let backupID = try XCTUnwrap(entry.backupID)
		XCTAssertNotNil(fixture.store.backup(id: backupID))
	}

	func testAutomaticHomebrewMismatchBlocksAndDoesNotUpgrade() throws {
		let fixture = try homebrew(automatic: true, candidate: signature("BBBBBBBBBB"))
		fixture.operation.start()

		XCTAssertNotNil(fixture.operation.error)
		XCTAssertEqual(fixture.calls(), ["fetch --cask target", "--cache --cask target"])
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(entry.outcome, .blocked)
		XCTAssertEqual(entry.isAutomatic, true)
		XCTAssertEqual(entry.toVersion, "2.0")
		XCTAssertEqual(fixture.log.entries.count, 1)
	}

	func testAutomaticHomebrewSkipsWhenNotVerifiable() throws {
		// The inspector could not read the download (a package, for example).
		let unreadable = try homebrew(automatic: true, candidate: nil)
		unreadable.operation.start()
		XCTAssertEqual(unreadable.log.entries.first?.outcome, .skippedUnverified)
		XCTAssertFalse(unreadable.calls().contains { $0.hasPrefix("upgrade") })

		// The installed app has no team to compare with.
		let adHoc = try homebrew(automatic: true, candidate: signature("AAAAAAAAAA"), installed: signature(nil, status: .adHoc))
		adHoc.operation.start()
		XCTAssertEqual(adHoc.log.entries.first?.outcome, .skippedUnverified)
		XCTAssertFalse(adHoc.calls().contains { $0.hasPrefix("upgrade") })
	}

	func testAutomaticHomebrewSkipsWhenTheDownloadIsMissing() throws {
		let fixture = try homebrew(automatic: true, candidate: signature("AAAAAAAAAA"), cacheExists: false)
		fixture.operation.start()
		XCTAssertNotNil(fixture.operation.error)
		XCTAssertEqual(fixture.log.entries.first?.outcome, .skippedUnverified)
		XCTAssertFalse(fixture.calls().contains { $0.hasPrefix("upgrade") })
	}

	func testAutomaticHomebrewSkipsWithoutBackup() throws {
		let fixture = try homebrew(automatic: true, candidate: signature("AAAAAAAAAA"), failingBackup: true)
		fixture.operation.start()
		XCTAssertNotNil(fixture.operation.error)
		XCTAssertEqual(fixture.log.entries.first?.outcome, .skippedNoBackup)
		XCTAssertEqual(fixture.log.entries.first?.isAutomatic, true)
		XCTAssertFalse(fixture.calls().contains { $0.hasPrefix("upgrade") })
	}

	func testAutomaticHomebrewFetchFailureIsLoggedAsFailed() throws {
		let fixture = try homebrew(automatic: true, fetchFails: true, candidate: signature("AAAAAAAAAA"))
		fixture.operation.start()
		XCTAssertNotNil(fixture.operation.error)
		XCTAssertEqual(fixture.calls(), ["fetch --cask target"])
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(entry.outcome, .failed)
		XCTAssertEqual(entry.isAutomatic, true)
		XCTAssertEqual(fixture.log.entries.count, 1)
	}

	func testManualHomebrewDownloadsFirstAndKeepsFailuresUnlogged() throws {
		let fixture = try homebrew(automatic: false, candidate: signature("BBBBBBBBBB"))
		fixture.operation.start()
		XCTAssertNil(fixture.operation.error)
		XCTAssertEqual(fixture.calls(), ["fetch --cask target", "upgrade --cask --greedy target"])
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertNil(entry.isAutomatic, "A manual update is not marked automatic")
	}

	// MARK: - Log

	func testOldLogEntriesStillDecode() throws {
		let json = """
		[{"id":"\(UUID().uuidString)","date":"2026-01-01T10:00:00Z","appName":"Old","bundleIdentifier":"com.example.old","appPath":"/tmp/Old.app","fromVersion":"1","toVersion":"2","method":"sparkle"}]
		"""
		let url = self.directory.appendingPathComponent("old/UpdateLog.json")
		try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		try Data(json.utf8).write(to: url)
		let entry = try XCTUnwrap(UpdateLog(fileURL: url).entries.first)
		XCTAssertNil(entry.isAutomatic)
		XCTAssertNil(entry.outcome)
		XCTAssertEqual(entry.appName, "Old")
	}

}
