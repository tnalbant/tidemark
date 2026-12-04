//
//  HomebrewAdoptionTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

private func makeBundle(name: String = "Foo", identifier: String = "com.example.foo", directory: String = "/Applications", source: App.Source = .none) -> App.Bundle {
	App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: identifier, fileURL: URL(fileURLWithPath: "\(directory)/\(name).app"), source: source, architecture: .unknown)
}

private func makeRepository(_ casks: [(token: String, apps: [String], identifiers: [String])]) throws -> UpdateRepository {
	let items = casks.map { cask -> String in
		let apps = cask.apps.map { "\"\($0)\"" }.joined(separator: ",")
		let trash = cask.identifiers.map { "\"~/Library/Preferences/\($0).plist\"" }.joined(separator: ",")
		let zap = cask.identifiers.isEmpty ? "" : ",{\"zap\":[{\"trash\":[\(trash)]}]}"
		return "{\"token\":\"\(cask.token)\",\"name\":[\"\(cask.token)\"],\"version\":\"2.0\",\"depends_on\":{},\"artifacts\":[{\"app\":[\(apps)]}\(zap)]}"
	}
	let json = "[" + items.joined(separator: ",") + "]"
	return UpdateRepository(entries: try JSONDecoder().decode([UpdateRepository.Entry].self, from: Data(json.utf8)))
}

private func makeScript(_ body: String, in test: XCTestCase) throws -> (root: URL, script: URL) {
	let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-adopt-\(UUID().uuidString)")
	try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
	test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
	let script = root.appendingPathComponent("brew")
	try Data("#!/bin/sh\n\(body)\n".utf8).write(to: script)
	try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
	return (root, script)
}

final class HomebrewAdoptionTests: XCTestCase {

	// MARK: - Eligibility

	func testEligibilityRequiresEveryCondition() throws {
		let (_, brew) = try makeScript("", in: self)
		let repository = try makeRepository([("foo", ["Foo.app"], ["com.example.foo"])])
		let bundle = makeBundle()
		let eligible = { (bundle: App.Bundle, repository: UpdateRepository, brew: URL?, installed: Bool) in
			HomebrewAdoption.eligibility(for: bundle, repository: repository, brew: brew, isInstalled: { _ in installed })
		}

		XCTAssertEqual(eligible(bundle, repository, brew, false), .eligible(token: "foo"))
		XCTAssertEqual(eligible(makeBundle(source: .vendor), repository, brew, false), .eligible(token: "foo"))

		XCTAssertEqual(eligible(bundle, repository, nil, false), .notEligible, "No brew")
		XCTAssertEqual(eligible(makeBundle(source: .sparkle), repository, brew, false), .notEligible, "Sparkle")
		XCTAssertEqual(eligible(makeBundle(source: .appStore), repository, brew, false), .notEligible, "App Store")
		XCTAssertEqual(eligible(makeBundle(source: .homebrew), repository, brew, false), .notEligible, "Homebrew")
		XCTAssertEqual(eligible(makeBundle(directory: "/Applications/Utilities"), repository, brew, false), .notEligible, "Subfolder")
		XCTAssertEqual(eligible(makeBundle(directory: "/Users/demo/Applications"), repository, brew, false), .notEligible, "Other folder")
		XCTAssertEqual(eligible(makeBundle(name: "Bar", identifier: "com.example.bar"), repository, brew, false), .notEligible, "No cask")
		XCTAssertEqual(eligible(bundle, repository, brew, true), .notEligible, "Already installed")
	}

	func testRejectsInvalidTokens() throws {
		let (_, brew) = try makeScript("", in: self)
		let repository = try makeRepository([("Foo", ["Foo.app"], [])])
		XCTAssertEqual(HomebrewAdoption.eligibility(for: makeBundle(), repository: repository, brew: brew, isInstalled: { _ in false }), .notEligible)
	}

	// MARK: - Strict matching

	func testAdoptionEntryMatchesNameAndIdentifier() throws {
		let repository = try makeRepository([("foo", ["Foo.app"], ["com.example.foo"])])
		XCTAssertEqual(repository.adoptionEntry(for: makeBundle())?.token, "foo")
		XCTAssertEqual(repository.adoptionEntry(for: makeBundle(identifier: "COM.EXAMPLE.FOO"))?.token, "foo")
	}

	func testAdoptionEntryAcceptsCaskWithoutIdentifiers() throws {
		let repository = try makeRepository([("foo", ["Foo.app"], [])])
		XCTAssertEqual(repository.adoptionEntry(for: makeBundle(identifier: "com.other.thing"))?.token, "foo")
	}

	func testAdoptionEntryRejectsFuzzyMatch() throws {
		let repository = try makeRepository([("foo-bar", ["Foo Bar Helper.app"], ["com.example.foobar"])])
		let bundle = makeBundle(name: "Foo Bar", identifier: "com.example.foobar")
		XCTAssertNotNil(repository.entry(for: bundle), "The guessing lookup finds the cask")
		XCTAssertNil(repository.adoptionEntry(for: bundle), "but its file name differs")
	}

	func testAdoptionEntryRejectsOtherIdentifiers() throws {
		let repository = try makeRepository([("foo", ["Foo.app"], ["com.example.foo"])])
		XCTAssertNil(repository.adoptionEntry(for: makeBundle(identifier: "org.unrelated.foo")))
	}

	// MARK: - Arguments

	func testBuildsTheInstallCommand() {
		XCTAssertEqual(HomebrewAdoption.installArguments(forCaskToken: "firefox"), ["install", "--cask", "--adopt", "firefox"])
		for token in ["../x", "-x", "Firefox", "", "a b"] {
			XCTAssertNil(HomebrewAdoption.installArguments(forCaskToken: token), token)
		}
	}

	// MARK: - Operation

	private func makeOperation(_ script: URL, root: URL, token: String = "foo", timeout: TimeInterval = 30) -> HomebrewAdoptOperation {
		HomebrewAdoptOperation(bundleIdentifier: "example.app", appIdentifier: root, caskToken: token, timeout: timeout, brewResolver: { script })
	}

	func testOperationRunsExactArguments() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-adopt-args-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		let args = root.appendingPathComponent("args"), env = root.appendingPathComponent("env")
		let script2 = try makeScript("printf '%s\\n' \"$@\" > '\(args.path)'\nprintf '%s,%s,%s' \"$HOMEBREW_NO_AUTO_UPDATE\" \"$HOMEBREW_NO_INSTALL_CLEANUP\" \"$NONINTERACTIVE\" > '\(env.path)'", in: self)
		let operation = makeOperation(script2.script, root: root)
		XCTAssertEqual(operation.serialGroup, "homebrew")
		XCTAssertNil(operation.logMethod)
		XCTAssertFalse(operation.makesBackup)
		operation.start()
		XCTAssertTrue(operation.isFinished)
		XCTAssertNil(operation.error)
		XCTAssertNil(operation.pendingBackup)
		XCTAssertEqual(try String(contentsOf: args, encoding: .utf8), "install\n--cask\n--adopt\nfoo\n")
		XCTAssertEqual(try String(contentsOf: env, encoding: .utf8), "1,1,1")
	}

	func testOperationReportsFailureWithOutput() throws {
		let (root, script) = try makeScript("echo 'out line'\necho 'simulated failure' >&2\nexit 1", in: self)
		let operation = makeOperation(script, root: root)
		operation.start()
		XCTAssertTrue(operation.isFinished)
		let error = try XCTUnwrap(operation.error as? LatestError)
		XCTAssertEqual(error.localizedDescription, NSLocalizedString("HomebrewAdoptFailedError", value: "Homebrew could not take over this app", comment: ""))
		let description = try XCTUnwrap(error.failureReason)
		XCTAssertTrue(description.contains("simulated failure"))
		XCTAssertTrue(description.contains("out line"))
	}

	func testOperationKeepsOnlyTheEndOfLongOutput() throws {
		let (root, script) = try makeScript("i=0\nwhile [ $i -lt 400 ]; do echo \"line $i\"; i=$((i+1)); done\nexit 2", in: self)
		let operation = makeOperation(script, root: root)
		operation.start()
		let description = try XCTUnwrap((operation.error as? LatestError)?.failureReason)
		XCTAssertLessThanOrEqual(description.count, 600)
		XCTAssertTrue(description.hasSuffix("line 399\n"))
	}

	func testOperationTimesOut() throws {
		let (root, script) = try makeScript("exec sleep 30", in: self)
		let operation = makeOperation(script, root: root, timeout: 0.5)
		operation.start()
		XCTAssertTrue(operation.isFinished)
		let error = try XCTUnwrap(operation.error as? LatestError)
		XCTAssertEqual(error.localizedDescription, NSLocalizedString("HomebrewAdoptFailedError", value: "Homebrew could not take over this app", comment: ""))
		XCTAssertEqual(error.failureReason, NSLocalizedString("HomebrewUpdateTimedOutError", value: "Homebrew took too long and was stopped.", comment: ""))
	}

	func testCancellingTerminatesBrew() throws {
		let (root, script) = try makeScript("touch started\nexec sleep 30", in: self)
		let operation = makeOperation(script, root: root)
		let finished = expectation(description: "operation finished")
		DispatchQueue.global().async {
			operation.start()
			finished.fulfill()
		}
		let marker = root.appendingPathComponent("started")
		let deadline = Date().addingTimeInterval(10)
		while !FileManager.default.fileExists(atPath: marker.path), Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
		operation.cancel()
		wait(for: [finished], timeout: 10)
		XCTAssertTrue(operation.isFinished)
		XCTAssertNil(operation.error)
	}

	func testInvalidTokenFails() throws {
		let (root, script) = try makeScript("exit 0", in: self)
		let operation = makeOperation(script, root: root, token: "../x")
		operation.start()
		XCTAssertNotNil(operation.error)
	}

	// MARK: - Model

	@MainActor
	func testModelHandsAppOverAndReportsTheResult() async throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-adopt-model-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		let installed = root.appendingPathComponent("installed")
		let (_, script) = try makeScript("touch '\(installed.path)'", in: self)
		let repository = try makeRepository([("foo", ["Foo.app"], ["com.example.foo"])])
		let store = HomebrewAdoptionStore(makeRepository: { repository }, brew: { script }, isInstalled: { _ in FileManager.default.fileExists(atPath: installed.path) })
		let queue = UpdateQueue()
		let model = HomebrewAdoptModel(store: store, queue: queue, makeOperation: { app, token in
			HomebrewAdoptOperation(bundleIdentifier: app.bundleIdentifier, appIdentifier: app.identifier, caskToken: token, brewResolver: { script })
		})
		let app = App(bundle: makeBundle(), update: nil, isIgnored: false)

		func waitUntil(_ condition: () -> Bool) async throws {
			let deadline = Date().addingTimeInterval(10)
			while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
		}

		model.show(app)
		try await waitUntil { model.token != nil }
		XCTAssertEqual(model.token, "foo")

		model.requestHandOver()
		XCTAssertTrue(model.showsConfirmation)
		model.confirm()
		try await waitUntil { model.handedOverAppName != nil }
		XCTAssertNil(model.failure)
		XCTAssertFalse(model.isRunning)
		XCTAssertEqual(model.handedOverAppName, "Foo")
		try await waitUntil { model.token == nil }
		XCTAssertNil(model.token, "Handed over apps are no longer offered")
	}

	@MainActor
	func testModelReportsFailure() async throws {
		let (_, script) = try makeScript("echo nope >&2\nexit 1", in: self)
		let repository = try makeRepository([("foo", ["Foo.app"], [])])
		let store = HomebrewAdoptionStore(makeRepository: { repository }, brew: { script }, isInstalled: { _ in false })
		let model = HomebrewAdoptModel(store: store, queue: UpdateQueue(), makeOperation: { app, token in
			HomebrewAdoptOperation(bundleIdentifier: app.bundleIdentifier, appIdentifier: app.identifier, caskToken: token, brewResolver: { script })
		})
		model.show(App(bundle: makeBundle(), update: nil, isIgnored: false))
		let deadline = Date().addingTimeInterval(10)
		while model.token == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
		model.confirm()
		while model.failure == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
		XCTAssertNotNil(model.failure)
		XCTAssertFalse(model.isRunning)
		XCTAssertEqual(model.token, "foo", "Still offered after a failure")
	}
}
