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
			guard case .indeterminate(let text) = AppActionState.make(progress, updateAvailable: true) else { return XCTFail(key) }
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
		guard case .indeterminate(let text) = model.state else { return XCTFail("expected the running operation's state, got \(model.state)") }
		XCTAssertEqual(text, status("InstallingUpdateStatus"))
		model.detach()
	}
}
