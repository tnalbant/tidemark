//
//  ReliabilityTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

// MARK: - Helpers

private func waitUntil(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
	let deadline = Date().addingTimeInterval(timeout)
	while Date() < deadline {
		if condition() { return true }
		RunLoop.current.run(until: Date().addingTimeInterval(0.02))
	}
	return condition()
}

/// An operation that stays in the executing state until it is finished by the test.
private final class FakeHangingOperation: StatefulOperation, @unchecked Sendable {
	override func execute() {}
}

/// An operation that finishes after a short while.
private final class FakeQuickOperation: StatefulOperation, @unchecked Sendable {
	override func execute() {
		DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { self.finish() }
	}
}

/// An update operation recording when it runs, to observe how the queue schedules it.
private final class FakeUpdateOperation: UpdateOperation, @unchecked Sendable {
	let group: String?
	let tracker: ConcurrencyTracker
	let duration: TimeInterval

	init(name: String, group: String?, tracker: ConcurrencyTracker, duration: TimeInterval = 0.15) {
		self.group = group
		self.tracker = tracker
		self.duration = duration
		super.init(bundleIdentifier: name, appIdentifier: URL(fileURLWithPath: "/Applications/\(name).app"))
	}

	override var serialGroup: String? { group }

	override func execute() {
		tracker.began(group)
		Thread.sleep(forTimeInterval: duration)
		tracker.ended(group)
		finish()
	}
}

private final class ConcurrencyTracker: @unchecked Sendable {
	private let lock = NSLock()
	private var running = [String: Int]()
	private(set) var maxRunning = [String: Int]()
	private(set) var finished = 0

	func began(_ group: String?) {
		lock.lock(); defer { lock.unlock() }
		let key = group ?? ""
		running[key, default: 0] += 1
		maxRunning[key] = max(maxRunning[key] ?? 0, running[key] ?? 0)
	}

	func ended(_ group: String?) {
		lock.lock(); defer { lock.unlock() }
		running[group ?? "", default: 0] -= 1
		finished += 1
	}

	var finishedCount: Int { lock.lock(); defer { lock.unlock() }; return finished }
}

private final class ScanDelegate: UpdateCheckProgressReporting {
	private let lock = NSLock()
	private var count = 0
	var finishCount: Int { lock.lock(); defer { lock.unlock() }; return count }

	func updateCheckerDidStartScanningForApps(_ updateChecker: UpdateCheckCoordinator) {}
	func updateChecker(_ updateChecker: UpdateCheckCoordinator, didStartCheckingApps numberOfApps: Int) {}
	func updateChecker(_ updateChecker: UpdateCheckCoordinator, didCheckApp: App) {}
	func updateCheckerDidFinishCheckingForUpdates(_ updateChecker: UpdateCheckCoordinator) {
		lock.lock(); count += 1; lock.unlock()
	}
}

// MARK: - Repository

final class RepositoryReliabilityTests: XCTestCase {

	func testOnceActionRunsExactlyOnceUnderContention() {
		let lock = NSLock()
		var runs = 0
		let once = OnceAction { lock.lock(); runs += 1; lock.unlock() }
		DispatchQueue.concurrentPerform(iterations: 50) { _ in once.perform() }
		XCTAssertEqual(runs, 1)
	}

	func testDispatchGroupLeavesOnceEvenWhenPerformedTwice() {
		let group = DispatchGroup()
		group.enter()
		let leave = OnceAction { group.leave() }
		leave.perform()
		leave.perform() // A second leave would crash.
		XCTAssertEqual(group.wait(timeout: .now() + 1), .success)
	}

	func testSessionConfigurationHasExplicitTimeouts() {
		let configuration = UpdateRepository.makeSessionConfiguration()
		XCTAssertEqual(configuration.timeoutIntervalForRequest, 30)
		XCTAssertEqual(configuration.timeoutIntervalForResource, 120)
		XCTAssertLessThan(configuration.timeoutIntervalForResource, URLSessionConfiguration.default.timeoutIntervalForResource)
	}

	func testFinalizeIsIdempotent() {
		let repository = UpdateRepository(entries: [])
		repository.finalize()
		repository.finalize()

		let bundle = App.Bundle(version: Version(versionNumber: "1", buildNumber: nil), name: "X", bundleIdentifier: "com.example.x", fileURL: URL(fileURLWithPath: "/Applications/X.app"), source: .none)
		let answered = expectation(description: "repository still answers")
		repository.updateInfo(for: bundle) { _, _, _, _, _, _ in answered.fulfill() }
		wait(for: [answered], timeout: 2)
	}
}

// MARK: - Scan watchdog

final class ScanWatchdogTests: XCTestCase {

	func testWatchdogEndsAHangingScanExactlyOnce() {
		let coordinator = UpdateCheckCoordinator(scanTimeout: 0.3)
		let delegate = ScanDelegate()
		coordinator.progressDelegate = delegate
		let hanging = FakeHangingOperation()

		coordinator.performUpdateCheck(with: [hanging], isFullCheck: true)

		XCTAssertTrue(waitUntil { delegate.finishCount == 1 }, "The scan must end although an operation never finishes")
		XCTAssertFalse(coordinator.isChecking)
		XCTAssertEqual(coordinator.lastOutcome, .failed(failedApps: 1))
		XCTAssertTrue(hanging.isCancelled)

		// A late finish of the hanging operation must not end the scan a second time.
		hanging.finish()
		RunLoop.current.run(until: Date().addingTimeInterval(0.5))
		XCTAssertEqual(delegate.finishCount, 1)
	}

	func testNormalCompletionIsNotEndedAgainByWatchdog() {
		let saved = UserDefaults.standard.object(forKey: "LastAutomaticCheckDate")
		addTeardownBlock {
			if let saved { UserDefaults.standard.set(saved, forKey: "LastAutomaticCheckDate") } else { UserDefaults.standard.removeObject(forKey: "LastAutomaticCheckDate") }
		}

		let coordinator = UpdateCheckCoordinator(scanTimeout: 0.4)
		let delegate = ScanDelegate()
		coordinator.progressDelegate = delegate

		coordinator.performUpdateCheck(with: [FakeQuickOperation()], isFullCheck: true)

		XCTAssertTrue(waitUntil { delegate.finishCount == 1 })
		RunLoop.current.run(until: Date().addingTimeInterval(0.8))
		XCTAssertEqual(delegate.finishCount, 1)
		XCTAssertFalse(coordinator.isChecking)
	}

	func testANewScanWorksAfterTheWatchdogFired() {
		let coordinator = UpdateCheckCoordinator(scanTimeout: 0.3)
		let delegate = ScanDelegate()
		coordinator.progressDelegate = delegate
		coordinator.performUpdateCheck(with: [FakeHangingOperation()], isFullCheck: true)
		XCTAssertTrue(waitUntil { delegate.finishCount == 1 })

		coordinator.performUpdateCheck(with: [FakeHangingOperation()], isFullCheck: true)
		XCTAssertTrue(waitUntil { delegate.finishCount == 2 }, "The queue of an ended scan must not block the next one")
	}
}

// MARK: - Self update

@MainActor
final class SelfUpdaterTests: XCTestCase {

	private let key = Data(repeating: 7, count: 32).base64EncodedString()

	func testNeedsASecureFeedAndASigningKey() {
		func isConfigured(_ info: [String: Any]?) -> Bool { SelfUpdater.isConfigured(info: info, isRunningTests: false) }
		XCTAssertTrue(isConfigured(["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": key]))
		XCTAssertFalse(isConfigured(["SUFeedURL": "https://example.com/appcast.xml"]), "Without a key nothing can be verified")
		XCTAssertFalse(isConfigured(["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": ""]))
		XCTAssertFalse(isConfigured(["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": "bm90IGEga2V5"]))
		XCTAssertFalse(isConfigured(["SUFeedURL": "http://example.com/appcast.xml", "SUPublicEDKey": key]))
		XCTAssertFalse(isConfigured(["SUPublicEDKey": key]))
		XCTAssertFalse(isConfigured(nil))
		XCTAssertFalse(SelfUpdater.shared.isAvailable, "Never in a test run")
	}

	func testWaitsForRunningUpdates() {
		var remaining = 3
		let done = expectation(description: "idle")
		SelfUpdater.whenIdle(isBusy: { remaining -= 1; return remaining > 0 }, interval: 0.01) {
			XCTAssertEqual(remaining, 0)
			done.fulfill()
		}
		XCTAssertEqual(remaining, 2, "Must not run while busy")
		wait(for: [done], timeout: 2)

		var ran = false
		SelfUpdater.whenIdle(isBusy: { false }) { ran = true }
		XCTAssertTrue(ran, "Runs right away when nothing is going on")
	}
}

// MARK: - Homebrew

final class HomebrewReliabilityTests: XCTestCase {

	private let identifier = URL(fileURLWithPath: "/Applications/FakeBrewApp.app")

	/// Creates an executable script standing in for brew. Real brew is never launched.
	private func fakeBrew(_ body: String) throws -> URL {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FakeBrew-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
		let script = directory.appendingPathComponent("brew")
		try "#!/bin/sh\n\(body)\n".write(to: script, atomically: true, encoding: .utf8)
		try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
		return script
	}

	private func makeOperation(_ body: String, timeout: TimeInterval = 30) throws -> HomebrewUpdateOperation {
		let script = try fakeBrew(body)
		return HomebrewUpdateOperation(bundleIdentifier: "com.example.fakebrew", appIdentifier: identifier, caskToken: "fakebrew", timeout: timeout, brewResolver: { _ in script })
	}

	private func run(_ operation: HomebrewUpdateOperation) {
		DispatchQueue.global().async { operation.start() }
	}

	func testSuccessfulUpgradeFinishesAndAnnouncesTheUpdate() throws {
		let announced = expectation(forNotification: .updateOperationDidFinish, object: identifier)
		let operation = try makeOperation("echo upgraded; exit 0")
		run(operation)
		wait(for: [announced], timeout: 10)
		XCTAssertTrue(waitUntil { operation.isFinished })
		XCTAssertNil(operation.error)
	}

	func testCancelIsNotReportedAsSuccess() throws {
		var announced = false
		let observer = NotificationCenter.default.addObserver(forName: .updateOperationDidFinish, object: identifier, queue: nil) { _ in announced = true }
		addTeardownBlock { NotificationCenter.default.removeObserver(observer) }

		let operation = try makeOperation("sleep 30")
		run(operation)
		XCTAssertTrue(waitUntil { operation.isExecuting })
		RunLoop.current.run(until: Date().addingTimeInterval(0.3))
		operation.cancel()

		XCTAssertTrue(waitUntil { operation.isFinished }, "Cancelling must stop brew")
		XCTAssertTrue(operation.isCancelled)
		XCTAssertNil(operation.error)
		RunLoop.current.run(until: Date().addingTimeInterval(0.2))
		XCTAssertFalse(announced, "A cancelled upgrade must not be announced as updated")
	}

	func testTimeoutTerminatesBrewAndFailsTheOperation() throws {
		var announced = false
		let observer = NotificationCenter.default.addObserver(forName: .updateOperationDidFinish, object: identifier, queue: nil) { _ in announced = true }
		addTeardownBlock { NotificationCenter.default.removeObserver(observer) }

		let operation = try makeOperation("sleep 30", timeout: 0.5)
		run(operation)
		XCTAssertTrue(waitUntil { operation.isFinished })
		XCTAssertNotNil(operation.error)
		XCTAssertFalse(announced)
	}

	func testFailingBrewReportsAnError() throws {
		let operation = try makeOperation("echo boom >&2; exit 3")
		run(operation)
		XCTAssertTrue(waitUntil { operation.isFinished })
		XCTAssertNotNil(operation.error)
	}

	func testLargeErrorOutputDoesNotBlockBrew() throws {
		let operation = try makeOperation("head -c 2000000 /dev/zero | tr '\\0' x >&2; exit 0", timeout: 20)
		run(operation)
		XCTAssertTrue(waitUntil(15) { operation.isFinished })
		XCTAssertNil(operation.error)
	}

	func testBrewDoesNotInheritStandardInput() throws {
		// `cat` only returns when its input is closed or empty.
		let operation = try makeOperation("cat >/dev/null; exit 0", timeout: 20)
		run(operation)
		XCTAssertTrue(waitUntil(10) { operation.isFinished })
		XCTAssertNil(operation.error)
	}

	func testRecognizesAnUpgradeThatChangedNothing() {
		XCTAssertTrue(HomebrewUpdateOperation.indicatesNothingUpgraded(""))
		XCTAssertTrue(HomebrewUpdateOperation.indicatesNothingUpgraded("Warning: Not upgrading firefox, the latest version is already installed"))
		XCTAssertFalse(HomebrewUpdateOperation.indicatesNothingUpgraded("==> Upgrading 1 outdated package:\n==> Purging files"))
		XCTAssertFalse(HomebrewUpdateOperation.indicatesNothingUpgraded("openssl is already installed\n🍺  firefox was successfully upgraded!"))
	}
}

// MARK: - Update queue

final class UpdateQueueSerialGroupTests: XCTestCase {

	func testHomebrewOperationsNeverRunConcurrently() {
		let queue = UpdateQueue()
		let tracker = ConcurrencyTracker()
		let names = (0..<4).map { "Brew\($0)" }
		names.forEach { queue.addOperation(FakeUpdateOperation(name: $0, group: "homebrew", tracker: tracker)) }

		XCTAssertTrue(waitUntil { tracker.finishedCount == names.count })
		XCTAssertEqual(tracker.maxRunning["homebrew"], 1)
	}

	func testOtherOperationsStillRunConcurrently() {
		let queue = UpdateQueue()
		let tracker = ConcurrencyTracker()
		(0..<3).forEach { queue.addOperation(FakeUpdateOperation(name: "Sparkle\($0)", group: nil, tracker: tracker, duration: 0.4)) }

		XCTAssertTrue(waitUntil { tracker.finishedCount == 3 })
		XCTAssertGreaterThan(tracker.maxRunning[""] ?? 0, 1)
	}

	func testCancelledHomebrewOperationDoesNotBlockTheNext() {
		let queue = UpdateQueue()
		let tracker = ConcurrencyTracker()
		let first = FakeUpdateOperation(name: "First", group: "homebrew", tracker: tracker, duration: 0.3)
		let second = FakeUpdateOperation(name: "Second", group: "homebrew", tracker: tracker, duration: 0.3)
		let third = FakeUpdateOperation(name: "Third", group: "homebrew", tracker: tracker, duration: 0.05)
		[first, second, third].forEach { queue.addOperation($0) }
		second.cancel()

		XCTAssertTrue(waitUntil { third.isFinished })
	}
}
