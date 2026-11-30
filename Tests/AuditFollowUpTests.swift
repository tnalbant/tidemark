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
