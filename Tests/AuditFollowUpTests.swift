//
//  AuditFollowUpTests.swift
//  LatestTests
//
//  Regression tests for the audit findings P2-8, P2-10, P2-13 and P2-14.
//

import XCTest
@testable import Latest

private func makeBundle(name: String) -> App.Bundle {
	App.Bundle(
		version: Version(versionNumber: "1.0", buildNumber: nil),
		name: name,
		bundleIdentifier: "com.example.\(name.lowercased().replacingOccurrences(of: " ", with: "-"))",
		fileURL: URL(fileURLWithPath: "/Applications/\(name).app"),
		source: .none
	)
}

// MARK: - P2-8

final class UpdateQueueForeignOperationTest: XCTestCase {
	func testForeignOperationDoesNotCrashLookups() {
		let queue = UpdateQueue()
		queue.isSuspended = true
		queue.addOperations([BlockOperation {}], waitUntilFinished: false)

		let identifier = URL(fileURLWithPath: "/Applications/Example.app")
		XCTAssertFalse(queue.contains(identifier))
		if case .none = queue.state(for: identifier) {} else { XCTFail("Expected no update state") }
		queue.cancelUpdate(for: identifier)

		queue.cancelAllOperations()
		queue.isSuspended = false
	}
}

// MARK: - P2-13

final class HomebrewRepositoryFailureTest: XCTestCase {

	private var originalProvider: (() -> Set<String>)!

	override func setUp() {
		originalProvider = HomebrewCheckerOperation.installedCaskTokens
	}

	override func tearDown() {
		HomebrewCheckerOperation.installedCaskTokens = originalProvider
	}

	func testAppNamesAreMatchedToInstalledCasks() {
		let tokens: Set<String> = ["visual-studio-code", "blender", "vlc"]
		XCTAssertTrue(HomebrewCheckerOperation.mayBeManagedByHomebrew(appName: "Visual Studio Code.app", installedTokens: tokens))
		XCTAssertTrue(HomebrewCheckerOperation.mayBeManagedByHomebrew(appName: "Blender.app", installedTokens: tokens))
		XCTAssertTrue(HomebrewCheckerOperation.mayBeManagedByHomebrew(appName: "VLC.app", installedTokens: tokens))
		XCTAssertFalse(HomebrewCheckerOperation.mayBeManagedByHomebrew(appName: "Pages.app", installedTokens: tokens))
		// Short names must not match by containment alone.
		XCTAssertFalse(HomebrewCheckerOperation.mayBeManagedByHomebrew(appName: "VL.app", installedTokens: tokens))
		XCTAssertFalse(HomebrewCheckerOperation.mayBeManagedByHomebrew(appName: "Blender.app", installedTokens: []))
	}

	func testMissingRepositoryOnlyFailsAppsThatLookManagedByHomebrew() {
		let tokens: Set<String> = ["blender"]
		XCTAssertEqual(HomebrewCheckerOperation.repositoryUnavailableError(for: makeBundle(name: "Blender"), installedTokens: tokens), .updateInfoUnavailable)
		XCTAssertEqual(HomebrewCheckerOperation.repositoryUnavailableError(for: makeBundle(name: "Pages"), installedTokens: tokens), .notManagedByHomebrew)
	}

	private func check(_ bundle: App.Bundle, repository: UpdateRepository?) -> Error? {
		let finished = expectation(description: "check finished")
		var receivedError: Error?
		let operation = HomebrewCheckerOperation(with: bundle, repository: repository) { result in
			if case .failure(let error) = result { receivedError = error }
			finished.fulfill()
		}
		OperationQueue().addOperation(operation)
		wait(for: [finished], timeout: 5)
		return receivedError
	}

	func testWithoutHomebrewCasksNoAppFails() {
		HomebrewCheckerOperation.installedCaskTokens = { [] }
		XCTAssertEqual(check(makeBundle(name: "Blender"), repository: nil) as? LatestError, .notManagedByHomebrew)
	}

	func testWithoutRepositoryOnlyMatchingAppFails() {
		HomebrewCheckerOperation.installedCaskTokens = { ["blender"] }
		XCTAssertEqual(check(makeBundle(name: "Blender"), repository: nil) as? LatestError, .updateInfoUnavailable)
		XCTAssertEqual(check(makeBundle(name: "Pages"), repository: nil) as? LatestError, .notManagedByHomebrew)
	}

	func testInstalledCaskTokensAreReadFromCaskroom() throws {
		let caskroom = FileManager.default.temporaryDirectory.appendingPathComponent("Caskroom-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: caskroom) }
		for token in ["blender", "visual-studio-code", "Not A Token"] {
			try FileManager.default.createDirectory(at: caskroom.appendingPathComponent(token), withIntermediateDirectories: true)
		}

		let missing = caskroom.appendingPathComponent("missing")
		XCTAssertEqual(HomebrewUpdateOperation.installedCaskTokens(in: [caskroom, missing]), ["blender", "visual-studio-code"])
	}
}

// MARK: - P2-14

final class RepositoryDecodingFailureTest: XCTestCase {
	func testEmptyCaskListIsRejected() {
		XCTAssertThrowsError(try UpdateRepository.parseEntries(from: Data("[]".utf8)))
	}

	func testCaskListWithoutAnyUsableEntryIsRejected() {
		let json = """
		[{"token":"broken"},{"token":"also-broken"}]
		"""
		XCTAssertThrowsError(try UpdateRepository.parseEntries(from: Data(json.utf8))) { error in
			XCTAssertEqual((error as? UpdateRepository.NoUsableEntriesError)?.failedEntries, 2)
		}
	}

	func testFailableDecodableKeepsTheError() throws {
		let decoded = try JSONDecoder().decode([FailableDecodable<Int>].self, from: Data(#"[1, "two"]"#.utf8))
		XCTAssertEqual(decoded.first?.base, 1)
		XCTAssertNil(decoded.first?.error)
		XCTAssertNil(decoded.last?.base)
		XCTAssertNotNil(decoded.last?.error)
	}
}

// MARK: - P2-10

final class WebContentLoaderFailureTest: XCTestCase {
	func testOnlyWebPagesAreAllowed() {
		XCTAssertTrue(WebContentLoader.isAllowedPageURL(URL(string: "https://example.com/notes")))
		XCTAssertFalse(WebContentLoader.isAllowedPageURL(URL(string: "http://example.com/notes")))
		XCTAssertFalse(WebContentLoader.isAllowedPageURL(URL(string: "file:///etc/hosts")))
		XCTAssertFalse(WebContentLoader.isAllowedPageURL(URL(string: "javascript:alert(1)")))
		XCTAssertFalse(WebContentLoader.isAllowedPageURL(URL(string: "someapp://open")))
		XCTAssertFalse(WebContentLoader.isAllowedPageURL(nil))
	}

	func testUnreachablePageReportsFailure() {
		let loader = WebContentLoader()
		let failed = expectation(description: "load failed")
		// Port 9 (discard) is closed on a normal Mac, so the connection is refused locally.
		loader.load(from: URL(string: "https://127.0.0.1:9/")!, timeout: 5) { result in
			if case .failure = result { failed.fulfill() }
		}
		wait(for: [failed], timeout: 10)
	}

	func testUnsupportedSchemeFailsImmediately() {
		let loader = WebContentLoader()
		var result: Result<String, Error>?
		loader.load(from: URL(fileURLWithPath: "/etc/hosts")) { result = $0 }
		guard case .failure = result else { return XCTFail("Expected a failure") }
	}
}

// MARK: - P2-9

final class SecureTransportTest: XCTestCase {
	func testAppTransportSecurityIsNotDisabled() throws {
		let transport = Bundle(for: UpdateRepository.self).object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any]
		XCTAssertNotEqual(transport?["NSAllowsArbitraryLoads"] as? Bool, true)
	}

	func testVendorAddressesRequireHTTPS() {
		XCTAssertNotNil(VSCodeProduct.validatedHTTPSURL("https://update.example.test/api"))
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("http://update.example.test/api"))
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("https://"))
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL(nil))
	}
}

// MARK: - P2-12

final class RepositoryConditionalRequestTest: XCTestCase {
	private let url = URL(string: "https://formulae.example.test/api/cask.json")!

	private func response(status: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
		HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/2", headerFields: headers)!
	}

	func testRequestSendsStoredValidators() {
		let validators = UpdateRepository.CacheValidators(entityTag: "\"abc\"", lastModified: "Mon, 30 Nov 2026 03:27:58 GMT")
		let request = UpdateRepository.request(for: url, validators: validators)
		XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"abc\"")
		XCTAssertEqual(request.value(forHTTPHeaderField: "If-Modified-Since"), "Mon, 30 Nov 2026 03:27:58 GMT")
		XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
	}

	func testRequestWithoutCacheAsksForEverything() {
		let request = UpdateRepository.request(for: url, validators: nil)
		XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
		XCTAssertNil(request.value(forHTTPHeaderField: "If-Modified-Since"))
	}

	func testResponsesAreClassified() {
		let body = Data("[]".utf8)
		XCTAssertEqual(UpdateRepository.fetchResult(data: Data(), response: response(status: 304), error: nil), .notModified)
		XCTAssertEqual(UpdateRepository.fetchResult(data: body, response: response(status: 200), error: nil), .data(body))
		XCTAssertEqual(UpdateRepository.fetchResult(data: body, response: response(status: 404), error: nil), .failed)
		XCTAssertEqual(UpdateRepository.fetchResult(data: Data(), response: response(status: 200), error: nil), .failed)
		XCTAssertEqual(UpdateRepository.fetchResult(data: nil, response: nil, error: URLError(.timedOut)), .failed)
	}

	func testValidatorsAreReadFromResponseAndStored() throws {
		let suite = "LatestTests-\(UUID().uuidString)"
		let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }

		XCTAssertNil(UpdateRepository.CacheValidators(response: response(status: 200)))
		let validators = try XCTUnwrap(UpdateRepository.CacheValidators(response: response(status: 200, headers: ["ETag": "\"abc\""])))
		XCTAssertEqual(validators.entityTag, "\"abc\"")
		XCTAssertNil(validators.lastModified)

		validators.store(for: "Test", in: defaults)
		XCTAssertEqual(UpdateRepository.CacheValidators.stored(for: "Test", in: defaults), validators)
		UpdateRepository.CacheValidators.remove(for: "Test", in: defaults)
		XCTAssertNil(UpdateRepository.CacheValidators.stored(for: "Test", in: defaults))
	}
}

// MARK: - P2-25

final class VendorEndpointOrderTest: XCTestCase {

	private func product(updateURL: String) throws -> VSCodeProduct {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let json = """
		{"updateUrl": "\(updateURL)", "quality": "stable", "version": "1.0.0", "commit": "0123456789abcdef", "nameShort": "Example Editor"}
		"""
		let file = directory.appendingPathComponent("product.json")
		try json.write(to: file, atomically: true, encoding: .utf8)
		return try XCTUnwrap(VSCodeProduct(url: file))
	}

	func testServicePathMakesExtendedEndpointPrimary() throws {
		let urls = try product(updateURL: "https://updates.example.test/updates").updateURLs(installedVersion: "1.0.0", platform: "darwin-arm64")
		XCTAssertEqual(urls.count, 2)
		XCTAssertEqual(urls.first?.absoluteString, "https://updates.example.test/updates/api/update/darwin-arm64/example-editor/1.0.0/0.0.0/stable")
		XCTAssertEqual(urls.last?.absoluteString, "https://updates.example.test/updates/api/update/darwin-arm64/stable/0123456789abcdef")
	}

	func testBareHostMakesStandardEndpointPrimary() throws {
		let urls = try product(updateURL: "https://updates.example.test").updateURLs(installedVersion: "1.0.0", platform: "darwin-arm64")
		XCTAssertEqual(urls.first?.absoluteString, "https://updates.example.test/api/update/darwin-arm64/stable/0123456789abcdef")
		XCTAssertEqual(urls.count, 2)
	}
}

// MARK: - P2-26

final class VersionSchemeMismatchTest: XCTestCase {

	private func scheme(_ installed: String, _ remote: String) -> Bool {
		HomebrewCheckerOperation.versionSchemesAreIncompatible(
			installed: Version(versionNumber: installed, buildNumber: nil),
			remote: Version(versionNumber: remote, buildNumber: nil))
	}

	func testYearSchemeVersusNormalVersionIsMismatch() {
		XCTAssertTrue(scheme("5.2.1", "2025.3"))
		XCTAssertTrue(scheme("2024.1", "5.2"))
	}

	func testSameSchemeIsComparable() {
		XCTAssertFalse(scheme("5.2.1", "5.3.0"))
		XCTAssertFalse(scheme("2024.1", "2025.3"))
	}

	func testMismatchHasOwnReadableErrorAndIsNotAFailure() {
		let error = LatestError.versionSchemeMismatch
		XCTAssertNotEqual(error, .notManagedByHomebrew)
		XCTAssertFalse(error.localizedDescription.isEmpty)
		XCTAssertNotEqual(error.localizedDescription, LatestError.notManagedByHomebrew.localizedDescription)
		XCTAssertNotNil(error.failureReason)
		XCTAssertTrue(UpdateCheckCoordinator.isExpectedNonResult(error))
		XCTAssertTrue(UpdateCheckCoordinator.isExpectedNonResult(LatestError.notManagedByHomebrew))
		XCTAssertFalse(UpdateCheckCoordinator.isExpectedNonResult(LatestError.updateInfoUnavailable))
	}
}

// MARK: - P2-27

final class StoredSettingsSafetyTest: XCTestCase {

	private let skippedKey = "SkippedVersionsKey"
	private let historyKey = "UpdateHistoryKey"
	private var savedSkipped: Any?
	private var savedHistory: Any?

	override func setUp() {
		savedSkipped = UserDefaults.standard.object(forKey: skippedKey)
		savedHistory = UserDefaults.standard.object(forKey: historyKey)
	}

	override func tearDown() {
		UserDefaults.standard.set(savedSkipped, forKey: skippedKey)
		UserDefaults.standard.set(savedHistory, forKey: historyKey)
	}

	func testSkipDoesNotOverwriteUnexpectedStoredType() {
		UserDefaults.standard.set("not a dictionary", forKey: skippedKey)
		SkippedVersions.skip(Version(versionNumber: "2.0", buildNumber: nil), for: "com.example.app")
		SkippedVersions.reset(for: "com.example.app")
		XCTAssertEqual(UserDefaults.standard.string(forKey: skippedKey), "not a dictionary")
		XCTAssertFalse(SkippedVersions.isSkipped(Version(versionNumber: "2.0", buildNumber: nil), for: "com.example.app"))
	}

	func testHistoryDoesNotOverwriteUnexpectedStoredType() {
		UserDefaults.standard.set(["unexpected"], forKey: historyKey)
		UpdateHistory.record(Version(versionNumber: "2.0", buildNumber: nil), for: "com.example.app")
		XCTAssertEqual(UserDefaults.standard.array(forKey: historyKey) as? [String], ["unexpected"])
	}

	func testConcurrentSkipsAreAllKept() {
		UserDefaults.standard.removeObject(forKey: skippedKey)
		let version = Version(versionNumber: "2.0", buildNumber: nil)
		DispatchQueue.concurrentPerform(iterations: 50) { index in
			SkippedVersions.skip(version, for: "com.example.app\(index)")
		}
		for index in 0..<50 {
			XCTAssertTrue(SkippedVersions.isSkipped(version, for: "com.example.app\(index)"))
		}
	}
}

// MARK: - P2-23

final class CaskInstalledVersionTest: XCTestCase {

	func testEmptyCaskFolderIsNotAnInstalledVersion() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: root) }
		let caskroom = root.appendingPathComponent("Caskroom")
		let fm = FileManager.default
		try fm.createDirectory(at: caskroom.appendingPathComponent("leftover/.metadata"), withIntermediateDirectories: true)
		try fm.createDirectory(at: caskroom.appendingPathComponent("example/1.2.3"), withIntermediateDirectories: true)

		XCTAssertFalse(HomebrewUpdateOperation.hasInstalledVersion(caskToken: "leftover", in: caskroom))
		XCTAssertTrue(HomebrewUpdateOperation.hasInstalledVersion(caskToken: "example", in: caskroom))
		XCTAssertFalse(HomebrewUpdateOperation.hasInstalledVersion(caskToken: "../example", in: caskroom))
	}

	func testBrewIsOnlyResolvedForInstalledVersionWhenRequired() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: root) }
		let fm = FileManager.default
		try fm.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
		let brew = root.appendingPathComponent("bin/brew")
		try "#!/bin/sh\n".write(to: brew, atomically: true, encoding: .utf8)
		try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
		try fm.createDirectory(at: root.appendingPathComponent("Caskroom/example"), withIntermediateDirectories: true)

		XCTAssertNotNil(HomebrewUpdateOperation.brewURL(forInstalledCask: "example", prefixes: [root.path]))
		XCTAssertNil(HomebrewUpdateOperation.brewURL(forInstalledCask: "example", prefixes: [root.path], requireInstalledVersion: true))
		try fm.createDirectory(at: root.appendingPathComponent("Caskroom/example/1.0"), withIntermediateDirectories: true)
		XCTAssertNotNil(HomebrewUpdateOperation.brewURL(forInstalledCask: "example", prefixes: [root.path], requireInstalledVersion: true))
	}
}

// MARK: - P2-4

final class FailedScanBackoffTest: XCTestCase {

	override func tearDown() {
		AutomationSettings.recordCheckResult(failed: false)
	}

	func testRetryDelayDoublesAndIsCapped() {
		XCTAssertEqual(AutomationSettings.retryDelay(afterFailures: 0), 0)
		XCTAssertEqual(AutomationSettings.retryDelay(afterFailures: 1), 30)
		XCTAssertEqual(AutomationSettings.retryDelay(afterFailures: 2), 60)
		XCTAssertEqual(AutomationSettings.retryDelay(afterFailures: 4), 240)
		XCTAssertEqual(AutomationSettings.retryDelay(afterFailures: 50), 3600)
	}

	func testFailuresDelayNextAttemptAndSuccessResets() throws {
		let now = Date()
		AutomationSettings.recordCheckResult(failed: true, at: now)
		AutomationSettings.recordCheckResult(failed: true, at: now)
		XCTAssertEqual(try XCTUnwrap(AutomationSettings.retryNotBefore).timeIntervalSince(now), 60, accuracy: 0.001)
		AutomationSettings.recordCheckResult(failed: false)
		XCTAssertNil(AutomationSettings.retryNotBefore)
	}
}

// MARK: - Vendor "no content" answer

final class VendorUpToDateAnswerTest: XCTestCase {
	private let url = URL(string: "https://update.example.test/api/update/darwin-arm64/stable/abcdef1")!

	private func response(_ status: Int) -> HTTPURLResponse {
		HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
	}

	func testNoContentMeansUpToDate() {
		guard case .upToDate = VendorUpdateCheckerOperation.vsCodeEndpointAnswer(data: Data(), response: response(204)) else {
			return XCTFail("204 must mean the installed build is current")
		}
	}

	func testMissingRouteIsUnusable() {
		guard case .unusable = VendorUpdateCheckerOperation.vsCodeEndpointAnswer(data: Data("{}".utf8), response: response(404)) else {
			return XCTFail("404 must fall back to the next endpoint")
		}
	}

	func testUpdateIsParsed() {
		let json = Data(#"{"productVersion":"1.140.0","timestamp":1764460800000}"#.utf8)
		guard case .update(let update) = VendorUpdateCheckerOperation.vsCodeEndpointAnswer(data: json, response: response(200)) else {
			return XCTFail("200 with a version must be an update")
		}
		XCTAssertEqual(update.version.versionNumber, "1.140.0")
	}
}
