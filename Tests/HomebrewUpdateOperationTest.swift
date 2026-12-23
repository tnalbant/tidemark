//
//  HomebrewUpdateOperationTest.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class HomebrewUpdateOperationTest: XCTestCase {

	private func caskroom(with tokens: [String]) throws -> URL {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("Caskroom-\(UUID().uuidString)")
		for token in tokens {
			try FileManager.default.createDirectory(at: url.appendingPathComponent(token), withIntermediateDirectories: true)
		}
		addTeardownBlock { try? FileManager.default.removeItem(at: url) }
		return url
	}

	func testIgnoresCaskThatHomebrewDoesNotManage() throws {
		let token = "latest-test-\(UUID().uuidString.lowercased())"
		let appName = "Latest Test \(UUID().uuidString).app"
		let json = """
		[{"token":"\(token)","name":["Latest Test"],"version":"2.0","depends_on":{},"artifacts":[{"app":["\(appName)"]}]}]
		"""
		let entries = try JSONDecoder().decode([UpdateRepository.Entry].self, from: Data(json.utf8))
		let repository = UpdateRepository(entries: entries)
		let bundle = App.Bundle(
			version: Version(versionNumber: "1.0", buildNumber: nil),
			name: appName,
			bundleIdentifier: "com.example.latesttest",
			fileURL: URL(fileURLWithPath: "/Applications/\(appName)"),
			source: .none
		)

		let expectation = expectation(description: "Homebrew checker finishes")
		let operation = HomebrewCheckerOperation(with: bundle, repository: repository) { result in
			if case .failure = result {
				expectation.fulfill()
			}
		}
		operation.start()
		wait(for: [expectation], timeout: 2)
	}

	func testRecognizesCasksThatHomebrewManages() throws {
		let caskroom = try caskroom(with: ["firefox", "powershell@preview"])
		XCTAssertTrue(HomebrewUpdateOperation.isInstalled(caskToken: "firefox", in: [caskroom]))
		XCTAssertTrue(HomebrewUpdateOperation.isInstalled(caskToken: "powershell@preview", in: [caskroom]))
		XCTAssertFalse(HomebrewUpdateOperation.isInstalled(caskToken: "zoom", in: [caskroom]), "Not installed through Homebrew")
	}

	func testChecksEveryCaskroom() throws {
		let first = try caskroom(with: [])
		let second = try caskroom(with: ["firefox"])
		XCTAssertTrue(HomebrewUpdateOperation.isInstalled(caskToken: "firefox", in: [first, second]))
	}

	func testBuildsTheUpgradeCommand() {
		XCTAssertEqual(HomebrewUpdateOperation.upgradeArguments(forCaskToken: "firefox"), ["upgrade", "--cask", "--greedy", "firefox"])
	}

	func testSelectsBrewFromCaskInstallation() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-test-\(UUID().uuidString)")
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		let first = root.appendingPathComponent("first")
		let second = root.appendingPathComponent("second")
		for prefix in [first, second] {
			try FileManager.default.createDirectory(at: prefix.appendingPathComponent("bin"), withIntermediateDirectories: true)
			let executable = prefix.appendingPathComponent("bin/brew")
			try Data("#!/bin/sh\n".utf8).write(to: executable)
			try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
		}
		try FileManager.default.createDirectory(at: second.appendingPathComponent("Caskroom/firefox"), withIntermediateDirectories: true)
		XCTAssertEqual(HomebrewUpdateOperation.brewURL(forInstalledCask: "firefox", prefixes: [first.path, second.path]), second.appendingPathComponent("bin/brew"))
	}

	func testRunsUpgradeAndReportsSuccess() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-run-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		let executable = root.appendingPathComponent("brew")
		let output = root.appendingPathComponent("args")
		try Data("#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(output.path)'\n".utf8).write(to: executable)
		try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
		let operation = HomebrewUpdateOperation(bundleIdentifier: "example.app", appIdentifier: root, caskToken: "firefox", brewResolver: { _ in executable })
		operation.start()
		XCTAssertTrue(operation.isFinished)
		XCTAssertNil(operation.error)
		XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "upgrade\n--cask\n--greedy\nfirefox\n")
	}

	/// Homebrew exits without an error when its list does not know the new version yet.
	func testReportsAnUpgradeThatChangedNothing() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-nothing-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		let executable = root.appendingPathComponent("brew")
		try Data("#!/bin/sh\necho 'Warning: Not upgrading firefox, the latest version is already installed'\n".utf8).write(to: executable)
		try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
		
		func run(versions: [String]) -> HomebrewUpdateOperation {
			var versions = versions
			let log = UpdateLog(fileURL: root.appendingPathComponent("\(UUID().uuidString).json"))
			let reader: UpdateLog.InstalledInfoReader = { _ in
				let version = versions.count > 1 ? versions.removeFirst() : versions[0]
				return (name: "Firefox", version: Version(versionNumber: version, buildNumber: nil))
			}
			let operation = HomebrewUpdateOperation(bundleIdentifier: "example.app", appIdentifier: root, caskToken: "firefox", updateLog: log, infoReader: reader, brewResolver: { _ in executable })
			operation.recordRetryDelays = []
			operation.start()
			XCTAssertTrue(operation.isFinished)
			return operation
		}
		XCTAssertNotNil(run(versions: ["1.0"]).error)
		XCTAssertNil(run(versions: ["1.0", "2.0"]).error, "The app did change, whatever Homebrew says")
	}

	/// Homebrew must refresh its list of casks, or it does not know the version Tidemark found.
	func testBrewRefreshesItsListButNotItself() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-env-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		let executable = root.appendingPathComponent("brew")
		try Data("#!/bin/sh\nprintf '%s,%s' \"$HOMEBREW_NO_AUTO_UPDATE\" \"$HOMEBREW_FORCE_API_AUTO_UPDATE\"\n".utf8).write(to: executable)
		try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
		let result = HomebrewUpdateOperation.runBrew(executable, arguments: [], timeout: 10, cancellation: .init())
		XCTAssertEqual(result.outputString, "1,1")
	}

	func testReportsBrewFailure() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent("brew-fail-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		let executable = root.appendingPathComponent("brew")
		try Data("#!/bin/sh\necho 'simulated failure' >&2\nexit 1\n".utf8).write(to: executable)
		try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
		let operation = HomebrewUpdateOperation(bundleIdentifier: "example.app", appIdentifier: root, caskToken: "firefox", brewResolver: { _ in executable })
		operation.start()
		XCTAssertTrue(operation.isFinished)
		XCTAssertNotNil(operation.error)
	}

	func testRejectsTokensThatCouldBeTakenForOptionsOrPaths() throws {
		for token in ["", "--force", "-x", "../firefox", "a/b", "fire fox", "a;b", "Firefox"] {
			XCTAssertFalse(HomebrewUpdateOperation.isValid(caskToken: token), "\(token) must not be passed to brew")
			XCTAssertNil(HomebrewUpdateOperation.upgradeArguments(forCaskToken: token))
		}
		let caskroom = try caskroom(with: ["firefox"])
		XCTAssertFalse(HomebrewUpdateOperation.isInstalled(caskToken: "../Caskroom/firefox", in: [caskroom]))
	}

}