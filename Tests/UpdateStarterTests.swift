//
//  UpdateStarterTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

private final class QueuedOperation: UpdateOperation, @unchecked Sendable {
	override func execute() {}
}

@MainActor
final class UpdateStarterTests: XCTestCase {

	private var open = Set<String>()
	private var started = [String]()
	private var quit = [String]()
	private var reopened = [String]()
	private var asked = [(names: [String], alsoClosed: Bool)]()
	private var choice = UpdateStarter.Choice.cancel
	private var external = [String]()

	private func app(_ name: String, builtIn: Bool = true) -> App {
		let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.starter.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/Starter-\(name).app"), source: .sparkle)
		let action: App.Update.Action = builtIn ? .builtIn(block: { _, _ in }) : .external(label: name, block: { [weak self] _ in MainActor.assumeIsolated { self?.external.append(name) } })
		return App(bundle: bundle, update: .success(App.Update(app: bundle, remoteVersion: Version(versionNumber: "2.0", buildNumber: nil), minimumOSVersion: nil, source: .sparkle, date: nil, releaseNotes: nil, updateAction: action)), isIgnored: false)
	}

	private func makeStarter() -> UpdateStarter {
		UpdateStarter(
			isRunning: { [unowned self] in self.open.contains($0.name) },
			ask: { [unowned self] apps, alsoClosed in self.asked.append((apps.map(\.name), alsoClosed)); return self.choice },
			quit: { [unowned self] in self.quit.append($0.name) },
			start: { [unowned self] in self.started.append($0.name) },
			reopen: { [unowned self] in self.reopened.append($0.name) }
		)
	}

	func testClosedAppsStartWithoutAQuestion() {
		self.makeStarter().update([self.app("A"), self.app("B")])
		XCTAssertEqual(started, ["A", "B"])
		XCTAssertTrue(asked.isEmpty)
	}

	func testCancellingTheQuestionUpdatesNothing() {
		self.open = ["A"]
		let starter = self.makeStarter()
		starter.update([self.app("A"), self.app("B")])
		XCTAssertEqual(asked.map(\.names), [["A"]])
		XCTAssertEqual(asked.first?.alsoClosed, true)
		XCTAssertTrue(started.isEmpty)
		XCTAssertFalse(starter.isWaiting(self.app("A").identifier))
	}

	func testOpenAppIsQuitUpdatedAndOpenedAgain() {
		self.open = ["A"]
		self.choice = .quitApps
		let starter = self.makeStarter()
		starter.update([self.app("A"), self.app("B")])
		XCTAssertEqual(quit, ["A"])
		XCTAssertEqual(started, ["B"], "A closed app does not wait for the others")
		XCTAssertTrue(starter.isWaiting(self.app("A").identifier))

		// Another app quitting changes nothing.
		starter.startWaitingApps()
		XCTAssertEqual(started, ["B"])

		self.open = []
		starter.startWaitingApps()
		XCTAssertEqual(started, ["B", "A"])
		XCTAssertEqual(reopened, ["A"])
		XCTAssertFalse(starter.isWaiting(self.app("A").identifier))
	}

	func testUpdateWhenQuitLeavesTheAppAlone() {
		self.open = ["A"]
		self.choice = .whenQuit
		let starter = self.makeStarter()
		starter.update(self.app("A"))
		XCTAssertTrue(quit.isEmpty)
		XCTAssertTrue(started.isEmpty)
		self.open = []
		starter.startWaitingApps()
		XCTAssertEqual(started, ["A"])
		XCTAssertTrue(reopened.isEmpty, "The user quit it, so it stays closed")
	}

	func testWaitingUpdateCanBeCancelledAndIsNotAskedAboutTwice() {
		self.open = ["A"]
		self.choice = .whenQuit
		let starter = self.makeStarter()
		starter.update(self.app("A"))
		starter.update(self.app("A"))
		XCTAssertEqual(asked.count, 1)
		XCTAssertEqual(starter.waitingCount, 1)

		let model = AppActionModel(app: self.app("A"), starter: starter)
		guard case .waitingForQuit = model.state else { return XCTFail("\(model.state)") }
		model.perform(self.app("A"))
		XCTAssertFalse(starter.isWaiting(self.app("A").identifier))
		guard case .update = model.state else { return XCTFail("\(model.state)") }
		model.detach()

		self.open = []
		starter.startWaitingApps()
		XCTAssertTrue(started.isEmpty)
	}

	/// Tidemark does not install these, so it is not up to Tidemark to quit them.
	func testExternalUpdatesAreHandedOverWithoutAQuestion() {
		self.open = ["Store"]
		let starter = self.makeStarter()
		starter.update(self.app("Store", builtIn: false))
		XCTAssertEqual(external, ["Store"])
		starter.update([self.app("Store", builtIn: false)])
		XCTAssertEqual(external, ["Store"], "Never as part of several updates")
		XCTAssertTrue(asked.isEmpty)
	}

	func testAppIsOpenedAgainOnlyWhenTheUpdateEnded() async {
		self.open = ["A"]
		self.choice = .quitApps
		let queue = UpdateQueue()
		let app = self.app("A")
		let operation = QueuedOperation(bundleIdentifier: app.bundleIdentifier, appIdentifier: app.identifier)
		var reopened = 0
		let starter = UpdateStarter(isRunning: { [unowned self] _ in !self.open.isEmpty }, ask: { _, _ in .quitApps }, quit: { _ in }, start: { _ in queue.addOperation(operation) }, reopen: { _ in reopened += 1 }, queue: queue)
		starter.update([app])
		self.open = []
		starter.startWaitingApps()
		XCTAssertEqual(reopened, 0)
		operation.progressState = .installing
		try? await Task.sleep(for: .milliseconds(100))
		XCTAssertEqual(reopened, 0)
		operation.finish(with: LatestError.updateInfoUnavailable)
		for _ in 0..<100 where reopened == 0 { try? await Task.sleep(for: .milliseconds(10)) }
		XCTAssertEqual(reopened, 1, "Also after a failed update")
	}
}

@MainActor
final class QuitGuardTests: XCTestCase {

	private var running = 2
	private var asked = 0
	private var quits = 0

	private func makeGuard(_ choice: QuitGuard.Choice) -> QuitGuard {
		QuitGuard(runningUpdates: { [unowned self] in self.running }, ask: { [unowned self] _ in self.asked += 1; return choice }, quit: { [unowned self] in self.quits += 1 }, interval: 0.01)
	}

	func testQuitsRightAwayWithoutUpdates() {
		self.running = 0
		XCTAssertTrue(self.makeGuard(.cancel).allowsQuitting())
		XCTAssertEqual(asked, 0)
	}

	func testStaysOpenWhenCancelled() async {
		XCTAssertFalse(self.makeGuard(.cancel).allowsQuitting())
		self.running = 0
		try? await Task.sleep(for: .milliseconds(60))
		XCTAssertEqual(quits, 0)
	}

	func testQuitsByItselfWhenTheUpdatesAreDone() async {
		let guardian = self.makeGuard(.whenDone)
		XCTAssertFalse(guardian.allowsQuitting())
		try? await Task.sleep(for: .milliseconds(60))
		XCTAssertEqual(quits, 0, "Updates are still running")
		self.running = 0
		for _ in 0..<100 where quits == 0 { try? await Task.sleep(for: .milliseconds(10)) }
		XCTAssertEqual(quits, 1)
		XCTAssertTrue(guardian.allowsQuitting())
	}

	func testUserCanInsist() {
		let guardian = self.makeGuard(.now)
		XCTAssertTrue(guardian.allowsQuitting())
		XCTAssertTrue(guardian.allowsQuitting())
		XCTAssertEqual(asked, 1)
	}
}

final class UpdateCancellationTests: XCTestCase {

	func testOnlySafeStatesCanBeCancelled() {
		let cancellable: [UpdateOperation.ProgressState] = [.pending, .initializing, .downloading(loadedSize: 1, totalSize: 2), .extracting(progress: 0.5)]
		let fixed: [UpdateOperation.ProgressState] = [.none, .installing, .cancelling, .error(LatestError.updateInfoUnavailable)]
		XCTAssertTrue(cancellable.allSatisfy(\.isCancellable))
		XCTAssertFalse(fixed.contains(where: \.isCancellable))
	}

	func testDownloadOfUnknownSizeCanBeCancelled() {
		guard case .indeterminate(_, canCancel: true) = AppActionState.make(.downloading(loadedSize: 0, totalSize: 0), updateAvailable: true) else { return XCTFail("expected a cancellable state") }
	}

	/// Creates a brew that writes down each command and sleeps in the given one.
	private func brew(sleepingIn command: String) throws -> (script: URL, calls: URL) {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-cancel-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		let script = root.appendingPathComponent("brew"), calls = root.appendingPathComponent("calls")
		try Data("#!/bin/sh\necho \"$1\" >> '\(calls.path)'\nif [ \"$1\" = \(command) ]; then sleep 1; fi\necho \"done $1\" >> '\(calls.path)'\necho '==> Upgrading'\n".utf8).write(to: script)
		try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
		return (script, calls)
	}

	private func run(cancelIn command: String) throws -> (operation: HomebrewUpdateOperation, calls: [String]) {
		let (script, calls) = try self.brew(sleepingIn: command)
		let app = script.deletingLastPathComponent()
		let operation = HomebrewUpdateOperation(bundleIdentifier: "example.app", appIdentifier: app, caskToken: "firefox", updateLog: UpdateLog(fileURL: app.appendingPathComponent("log.json")), infoReader: { _ in nil }, brewResolver: { _ in script })
		let finished = expectation(description: "finished")
		DispatchQueue.global().async { operation.start(); finished.fulfill() }
		let read = { ((try? String(contentsOf: calls, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
		let deadline = Date().addingTimeInterval(5)
		while !read().contains(command), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
		operation.cancel()
		wait(for: [finished], timeout: 10)
		return (operation, read())
	}

	func testCancellingTheHomebrewDownloadInstallsNothing() throws {
		let result = try self.run(cancelIn: "fetch")
		XCTAssertTrue(result.operation.isCancelled)
		XCTAssertNil(result.operation.error)
		XCTAssertFalse(result.calls.contains("upgrade"))
	}

	/// Stopping brew while it replaces the app would leave it half installed.
	func testHomebrewInstallIsNotInterrupted() throws {
		let result = try self.run(cancelIn: "upgrade")
		XCTAssertFalse(result.operation.isCancelled)
		XCTAssertTrue(result.calls.contains("done upgrade"))
	}
}
