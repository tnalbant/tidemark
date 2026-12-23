//
//  RedesignActionTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

private final class IdleUpdateOperation: UpdateOperation, @unchecked Sendable {
	override func execute() {}
}

final class RedesignActionStateTest: XCTestCase {
	private func status(_ key: String) -> String { NSLocalizedString(key, comment: "") }

	func testNoProgressDependsOnAvailability() {
		guard case .update = AppActionState.make(.none, updateAvailable: true) else { return XCTFail("expected update") }
		guard case .open = AppActionState.make(.none, updateAvailable: false) else { return XCTFail("expected open") }
	}

	func testProgressFractions() {
		func fraction(_ p: UpdateOperation.ProgressState) -> Double? {
			if case .progress(let value, _) = AppActionState.make(p, updateAvailable: true) { return value }
			return nil
		}
		XCTAssertEqual(fraction(.downloading(loadedSize: 50, totalSize: 100)), 0.375)
		XCTAssertEqual(fraction(.downloading(loadedSize: 50, totalSize: 0)), 0)
		XCTAssertEqual(fraction(.extracting(progress: 0.5)), 0.875)
	}

	func testIndeterminateStates() {
		let cases: [(UpdateOperation.ProgressState, String)] = [
			(.pending, "WaitingUpdateStatus"), (.initializing, "InitializingUpdateStatus"),
			(.installing, "InstallingUpdateStatus"), (.cancelling, "CancellingUpdateStatus")
		]
		for (progress, key) in cases {
			guard case .indeterminate(let text, _) = AppActionState.make(progress, updateAvailable: true) else { return XCTFail(key) }
			XCTAssertEqual(text, status(key))
		}
	}

	func testErrorIsFailed() {
		guard case .failed(let error) = AppActionState.make(.error(LatestError.updateInfoUnavailable), updateAvailable: true) else { return XCTFail("expected failure") }
		XCTAssertEqual(error.localizedDescription, LatestError.updateInfoUnavailable.localizedDescription)
	}

	@MainActor
	func testNewModelReadsCurrentQueueState() {
		let url = URL(fileURLWithPath: "/Applications/RedesignQueued.app")
		let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: "RedesignQueued", bundleIdentifier: "com.example.redesignqueued", fileURL: url, source: .sparkle)
		let app = App(bundle: bundle, update: nil, isIgnored: false)
		let operation = IdleUpdateOperation(bundleIdentifier: bundle.bundleIdentifier, appIdentifier: app.identifier)
		UpdateQueue.shared.addOperation(operation)
		defer {
			operation.cancel()
			operation.finish()
		}
		operation.progressState = .installing

		let model = AppActionModel(app: app)
		guard case .indeterminate(let text, canCancel: false) = model.state else { return XCTFail("expected the running operation's state, got \(model.state)") }
		XCTAssertEqual(text, status("InstallingUpdateStatus"))
		model.detach()
	}

	private func makeApp(_ name: String, remote: String? = nil, action: @escaping () -> Void = {}) -> App {
		let url = URL(fileURLWithPath: "/Applications/\(name).app")
		let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.\(name.lowercased())", fileURL: url, source: .vendor)
		let update = remote.map { App.Update(app: bundle, remoteVersion: Version(versionNumber: $0, buildNumber: nil), minimumOSVersion: nil, source: .vendor, date: nil, releaseNotes: nil, updateAction: .external(label: name, block: { _ in action() })) }
		return App(bundle: bundle, update: update.map { .success($0) }, isIgnored: false)
	}

	private func drainMainQueue() async {
		await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
	}

	private func waitUntilRemoved(_ identifier: App.Bundle.Identifier) async {
		await drainMainQueue()
		for _ in 0..<300 where UpdateQueue.shared.contains(identifier) {
			try? await Task.sleep(for: .milliseconds(10))
		}
		XCTAssertFalse(UpdateQueue.shared.contains(identifier))
	}

	@MainActor
	func testFailureWhileNobodyWatchedIsStillShown() async {
		let app = makeApp("RedesignFailed", remote: "2.0")
		let operation = IdleUpdateOperation(bundleIdentifier: app.bundleIdentifier, appIdentifier: app.identifier)
		UpdateQueue.shared.addOperation(operation)
		operation.finish(with: LatestError.updateInfoUnavailable)
		await waitUntilRemoved(app.identifier)

		let model = AppActionModel(app: app)
		guard case .failed = model.state else { return XCTFail("expected the earlier failure, got \(model.state)") }
		model.detach()

		// Once there is nothing left to update, the old failure no longer matters.
		let current = AppActionModel(app: makeApp("RedesignFailed"))
		guard case .open = current.state else { return XCTFail("expected open, got \(current.state)") }
		current.detach()

		// A new attempt replaces the failure.
		let retry = IdleUpdateOperation(bundleIdentifier: app.bundleIdentifier, appIdentifier: app.identifier)
		UpdateQueue.shared.addOperation(retry)
		retry.cancel()
		retry.finish()
		await waitUntilRemoved(app.identifier)
		let after = AppActionModel(app: app)
		guard case .update = after.state else { return XCTFail("expected update, got \(after.state)") }
		after.detach()
	}

	@MainActor
	func testButtonActsOnTheNewestInformationAboutTheApp() async {
		let performed = expectation(description: "newest update performed")
		var performedOld = false
		let model = AppActionModel(app: makeApp("RedesignNewer", remote: "2.0", action: { performedOld = true }))
		model.perform(makeApp("RedesignNewer", remote: "3.0", action: { performed.fulfill() }))
		await fulfillment(of: [performed], timeout: 2)
		XCTAssertFalse(performedOld)
		model.detach()
	}
}

final class ActionButtonInputsTest: XCTestCase {

	private let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: "Example", bundleIdentifier: "com.example.inputs", fileURL: URL(fileURLWithPath: "/Applications/Example.app"), source: .github)

	private func update(to version: String) -> App.Update {
		App.Update(app: self.bundle, remoteVersion: Version(versionNumber: version, buildNumber: nil), minimumOSVersion: nil, source: .github, date: nil, releaseNotes: nil, updateAction: .builtIn(block: { _, _ in }))
	}

	/// The button follows what an app snapshot says, not which object it is.
	func testAnUpdateThatArrivesChangesTheInputs() {
		let before = ActionButton.Inputs(App(bundle: self.bundle, update: nil, isIgnored: false))
		let after = ActionButton.Inputs(App(bundle: self.bundle, update: .success(self.update(to: "2.0")), isIgnored: false))
		XCTAssertFalse(before.updateAvailable)
		XCTAssertTrue(after.updateAvailable)
		XCTAssertNotEqual(before, after)
	}

	func testTheSameInformationInANewSnapshotKeepsTheInputs() {
		let first = ActionButton.Inputs(App(bundle: self.bundle, update: .success(self.update(to: "2.0")), isIgnored: false))
		let second = ActionButton.Inputs(App(bundle: self.bundle, update: .success(self.update(to: "2.0")), isIgnored: false))
		XCTAssertEqual(first, second)
	}

	func testANewerRemoteVersionChangesTheInputs() {
		let first = ActionButton.Inputs(App(bundle: self.bundle, update: .success(self.update(to: "2.0")), isIgnored: false))
		let second = ActionButton.Inputs(App(bundle: self.bundle, update: .success(self.update(to: "3.0")), isIgnored: false))
		XCTAssertNotEqual(first, second)
	}
}
