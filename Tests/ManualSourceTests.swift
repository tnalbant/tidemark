//
//  ManualSourceTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

// MARK: - Stub

/// Answers every request from `handler` and records what was asked. No request leaves the process.
private final class StubURLProtocol: URLProtocol {
	struct Answer {
		var status = 200
		var headers = [String: String]()
		var body = Data()
		var error: Error?
	}

	nonisolated(unsafe) static var handler: (URLRequest) -> Answer = { _ in Answer() }
	nonisolated(unsafe) static var requests = [URLRequest]()
	private static let lock = NSLock()

	static func reset() {
		lock.lock()
		requests = []
		handler = { _ in Answer() }
		lock.unlock()
	}

	static var recorded: [URLRequest] {
		lock.lock()
		defer { lock.unlock() }
		return requests
	}

	override class func canInit(with request: URLRequest) -> Bool { true }
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

	override func startLoading() {
		Self.lock.lock()
		Self.requests.append(request)
		let handler = Self.handler
		Self.lock.unlock()

		let answer = handler(request)
		if let error = answer.error {
			client?.urlProtocol(self, didFailWithError: error)
			return
		}
		let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: answer.body)
		client?.urlProtocolDidFinishLoading(self)
	}

	override func stopLoading() {}
}

private func releaseJSON(tag: String = "v2.0.0", url: String = "https://github.com/example/tool/releases/tag/v2.0.0", body: String? = "<p>Notes</p>", draft: Bool = false, prerelease: Bool = false) -> Data {
	var object: [String: Any] = ["tag_name": tag, "html_url": url, "published_at": "2024-05-01T10:00:00Z", "draft": draft, "prerelease": prerelease]
	if let body { object["body_html"] = body }
	return try! JSONSerialization.data(withJSONObject: object)
}

private let repo = GitHubRepository(owner: "example", name: "tool")

private func bundle(version: String = "1.0.0", source: App.Source = .none, identifier: String = "test.example.tool") -> App.Bundle {
	App.Bundle(version: Version(versionNumber: version, buildNumber: nil), name: "Tool", bundleIdentifier: identifier, fileURL: URL(fileURLWithPath: "/Users/demo/Applications/Tool.app"), source: source, architecture: .unknown)
}

// MARK: - Parser

final class GitHubRepositoryParserTests: XCTestCase {

	private func parsed(_ input: String) -> String? {
		if case .success(let repository) = GitHubRepository.parse(input) { return repository.slug }
		return nil
	}

	private func error(_ input: String) -> GitHubRepository.ParseError? {
		if case .failure(let error) = GitHubRepository.parse(input) { return error }
		return nil
	}

	func testAcceptedForms() {
		let accepted = [
			"owner/repo", "  owner/repo  ", "owner/repo/", "owner/repo.git",
			"github.com/owner/repo", "www.github.com/owner/repo", "GitHub.com/owner/repo",
			"https://github.com/owner/repo", "http://github.com/owner/repo",
			"https://github.com/owner/repo/", "https://github.com/owner/repo.git",
			"https://github.com/owner/repo/releases", "https://github.com/owner/repo/releases/tag/v1",
			"https://github.com/owner/repo/tree/main", "https://github.com/owner/repo?tab=readme#top",
			"https://www.github.com/owner/repo",
		]
		for input in accepted {
			XCTAssertEqual(parsed(input), "owner/repo", input)
		}
		XCTAssertEqual(parsed("my-org/my.repo_1"), "my-org/my.repo_1")
		XCTAssertEqual(parsed("a/.github"), "a/.github")
	}

	func testRejectedInputs() {
		let rejected = [
			"https://gist.github.com/owner/repo", "https://api.github.com/repos/owner/repo",
			"https://github.com.evil.test/owner/repo", "https://raw.githubusercontent.com/owner/repo/main/a",
			"https://example.test/owner/repo", "example.test/owner/repo",
			"https://user@github.com/owner/repo", "user@github.com/owner/repo",
			"https://github.com:8080/owner/repo", "github.com:443/owner/repo",
			"ssh://git@github.com/owner/repo", "git@github.com:owner/repo.git", "file:///owner/repo", "file:/owner/repo", "ftp://github.com/owner/repo",
			"owner", "https://github.com/owner", "https://github.com", "github.com/owner", "owner/",
			"a/b/c", "owner/repo/releases",
			"-owner/repo", "owner-/repo", "own--er/repo", "own er/repo", "owner/re po", "owner/..", "owner/.", "owner/.git",
			"\(String(repeating: "a", count: 40))/repo", "owner/\(String(repeating: "r", count: 101))",
		]
		for input in rejected {
			XCTAssertNil(parsed(input), input)
		}
	}

	func testErrorKinds() {
		XCTAssertEqual(error(""), .empty)
		XCTAssertEqual(error("   \n"), .empty)
		XCTAssertEqual(error("https://example.test/a/b"), .notGitHub)
		XCTAssertEqual(error("https://gist.github.com/a/b"), .notGitHub)
		XCTAssertEqual(error("ssh://git@github.com/a/b"), .notGitHub)
		XCTAssertEqual(error("owner"), .invalidFormat)
		XCTAssertEqual(error("https://github.com/owner"), .invalidFormat)
		XCTAssertEqual(error("-a/b"), .invalidFormat)
		for kind in [GitHubRepository.ParseError.empty, .notGitHub, .invalidFormat] {
			XCTAssertFalse(kind.localizedDescription.isEmpty)
			XCTAssertNotNil(kind.errorDescription)
		}
	}

	func testDerivedAddresses() {
		XCTAssertEqual(repo.slug, "example/tool")
		XCTAssertEqual(repo.pageURL.absoluteString, "https://github.com/example/tool")
		XCTAssertEqual(repo.latestReleaseAPIURL.absoluteString, "https://api.github.com/repos/example/tool/releases/latest")
	}
}

// MARK: - Store

final class ManualSourcesStoreTests: XCTestCase {
	private var previous: UserDefaults!

	override func setUp() {
		super.setUp()
		previous = ManualSources.defaults
		ManualSources.defaults = UserDefaults(suiteName: "ManualSourceTests.\(UUID().uuidString)")!
	}

	override func tearDown() {
		ManualSources.defaults = previous
		super.tearDown()
	}

	func testRoundTripAndNotification() {
		XCTAssertNil(ManualSources.repository(for: "a.b"))

		let set = expectation(forNotification: .manualSourcesDidChange, object: "a.b")
		ManualSources.set(repo, for: "a.b")
		wait(for: [set], timeout: 1)
		XCTAssertEqual(ManualSources.repository(for: "a.b"), repo)
		XCTAssertNil(ManualSources.repository(for: "other"))

		let removed = expectation(forNotification: .manualSourcesDidChange, object: "a.b")
		ManualSources.set(nil, for: "a.b")
		wait(for: [removed], timeout: 1)
		XCTAssertNil(ManualSources.repository(for: "a.b"))
	}

	func testRemovingNothingPostsNothing() {
		let silent = expectation(forNotification: .manualSourcesDidChange, object: nil)
		silent.isInverted = true
		ManualSources.set(nil, for: "none")
		wait(for: [silent], timeout: 0.2)
	}

	func testInvalidStoredValueIsIgnored() {
		ManualSources.defaults.set(["a.b": "not a repo", "c.d": "owner/name"], forKey: "ManualSourcesKey")
		XCTAssertNil(ManualSources.repository(for: "a.b"))
		XCTAssertEqual(ManualSources.repository(for: "c.d"), GitHubRepository(owner: "owner", name: "name"))
	}

	func testCanAddSource() {
		XCTAssertTrue(ManualSources.canAddSource(for: .none))
		XCTAssertTrue(ManualSources.canAddSource(for: .vendor))
		XCTAssertTrue(ManualSources.canAddSource(for: .homebrew))
		XCTAssertFalse(ManualSources.canAddSource(for: .sparkle))
		XCTAssertFalse(ManualSources.canAddSource(for: .appStore))
		XCTAssertFalse(ManualSources.canAddSource(for: .github))
	}

	func testGitHubSourceBasics() {
		XCTAssertEqual(App.Source.github.rawValue, "github")
		XCTAssertEqual(App.Source.github.badgeName, "GitHub")
		XCTAssertEqual(App.Source.github.sourceName, "GitHub")
		XCTAssertNil(App.Source.github.sourceIcon)
		XCTAssertEqual(App.Source.github.supportState, .limited)
	}

	func testCoordinatorChoosesGitHubOnlyWithManualSource() {
		let make = { (source: App.Source) in
			UpdateCheckCoordinator.operation(forChecking: bundle(source: source), repository: nil) { _ in }
		}

		XCTAssertFalse(make(.vendor) is GitHubReleaseCheckerOperation)
		XCTAssertFalse(make(.none) is GitHubReleaseCheckerOperation)

		ManualSources.set(repo, for: "test.example.tool")
		XCTAssertTrue(make(.vendor) is GitHubReleaseCheckerOperation)
		XCTAssertTrue(make(.none) is GitHubReleaseCheckerOperation)
		XCTAssertTrue(make(.homebrew) is GitHubReleaseCheckerOperation)
		XCTAssertFalse(make(.sparkle) is GitHubReleaseCheckerOperation)
		XCTAssertFalse(make(.appStore) is GitHubReleaseCheckerOperation)

		ManualSources.set(nil, for: "test.example.tool")
		XCTAssertFalse(make(.vendor) is GitHubReleaseCheckerOperation)
	}

	func testOperationIsNeverChosenByURL() {
		XCTAssertFalse(GitHubReleaseCheckerOperation.canPerformUpdateCheck(forAppAt: URL(fileURLWithPath: "/Users/demo/Applications/Tool.app")))
		XCTAssertEqual(GitHubReleaseCheckerOperation.sourceType, .github)
	}
}

// MARK: - Update building

final class GitHubUpdateBuildingTests: XCTestCase {

	private func version(_ tag: String) -> String? {
		GitHubReleaseCheckerOperation.version(fromTag: tag)?.versionNumber
	}

	func testTagCleaning() {
		XCTAssertEqual(version("v1.2.3"), "1.2.3")
		XCTAssertEqual(version("V2"), "2")
		XCTAssertEqual(version("1.0"), "1.0")
		XCTAssertEqual(version("  v3.1 "), "3.1")
		XCTAssertNil(version("version-1"))
		XCTAssertNil(version("v"))
		XCTAssertNil(version("vNext"))
		XCTAssertNil(version("release-1.0"))
		XCTAssertNil(version(""))
		XCTAssertNil(version("vv1.0"))
	}

	private func release(tag: String = "v2.0.0", url: String = "https://github.com/example/tool/releases/tag/v2.0.0", body: String? = nil) -> GitHubRelease {
		GitHubRelease(tag: tag, htmlURL: url, bodyHTML: body, publishedAt: Date(timeIntervalSince1970: 1_700_000_000))
	}

	func testUpdateIsBuiltForGitHub() throws {
		let app = bundle()
		let update = try GitHubReleaseCheckerOperation.makeUpdate(for: app, release: release(), repository: repo).get()
		XCTAssertEqual(update.source, .github)
		XCTAssertEqual(update.remoteVersion.versionNumber, "2.0.0")
		XCTAssertEqual(update.date, Date(timeIntervalSince1970: 1_700_000_000))
		XCTAssertEqual(update.externalUpdaterName, "GitHub")
		XCTAssertTrue(update.updateAvailable)
		XCTAssertNil(update.minimumOSVersion)
	}

	func testReleasePageFallsBackForForeignHosts() {
		let page = { (url: String) in GitHubReleaseCheckerOperation.releasePageURL(for: self.release(tag: "v1 beta", url: url), repository: repo).absoluteString }
		XCTAssertEqual(page("https://github.com/example/tool/releases/tag/v2"), "https://github.com/example/tool/releases/tag/v2")
		XCTAssertEqual(page("https://evil.example.test/x"), "https://github.com/example/tool/releases/tag/v1%20beta")
		XCTAssertEqual(page("http://github.com/example/tool/releases/tag/v2"), "https://github.com/example/tool/releases/tag/v1%20beta")
		XCTAssertEqual(page(""), "https://github.com/example/tool/releases/tag/v1%20beta")
	}

	func testReleaseNotesChoice() {
		if case .html(let html) = GitHubReleaseCheckerOperation.releaseNotes(for: release(body: "<p>Hi</p>"), repository: repo) {
			XCTAssertEqual(html, "<p>Hi</p>")
		} else {
			XCTFail("A body should be shown as HTML")
		}
		for empty in [nil, "", "  \n"] {
			if case .url(let url) = GitHubReleaseCheckerOperation.releaseNotes(for: release(body: empty), repository: repo) {
				XCTAssertEqual(url.absoluteString, "https://github.com/example/tool/releases.atom")
			} else {
				XCTFail("An empty body should use the release feed")
			}
		}
	}

	func testIncompatibleSchemeIsRejected() {
		let result = GitHubReleaseCheckerOperation.makeUpdate(for: bundle(version: "3.2"), release: release(tag: "2024.1"), repository: repo)
		XCTAssertEqual(result.failureValue, .githubVersionUnusable(tag: "2024.1"))
		XCTAssertTrue(Version.schemesAreIncompatible(installed: Version(versionNumber: "3.2", buildNumber: nil), remote: Version(versionNumber: "2024.1", buildNumber: nil)))
		XCTAssertFalse(Version.schemesAreIncompatible(installed: Version(versionNumber: "2023.4", buildNumber: nil), remote: Version(versionNumber: "2024.1", buildNumber: nil)))
	}

	func testUnusableTagIsRejected() {
		let result = GitHubReleaseCheckerOperation.makeUpdate(for: bundle(), release: release(tag: "nightly"), repository: repo)
		XCTAssertEqual(result.failureValue, .githubVersionUnusable(tag: "nightly"))
	}

	func testReleaseParsing() throws {
		let release = try XCTUnwrap(GitHubRelease.parse(releaseJSON()))
		XCTAssertEqual(release.tag, "v2.0.0")
		XCTAssertEqual(release.bodyHTML, "<p>Notes</p>")
		XCTAssertEqual(release.publishedAt, ISO8601DateFormatter().date(from: "2024-05-01T10:00:00Z"))
		XCTAssertNil(GitHubRelease.parse(releaseJSON(draft: true)))
		XCTAssertNil(GitHubRelease.parse(releaseJSON(prerelease: true)))
		XCTAssertNil(GitHubRelease.parse(Data("nope".utf8)))
		XCTAssertNil(GitHubRelease.parse(Data("{}".utf8)))
	}

	func testHugeBodyIsCapped() throws {
		let body = String(repeating: "a", count: GitHubReleaseCheckerOperation.maxBodyLength + 5000)
		let release = try XCTUnwrap(GitHubRelease.parse(releaseJSON(body: body)))
		XCTAssertEqual(release.bodyHTML?.utf8.count, GitHubReleaseCheckerOperation.maxBodyLength)
	}

	func testErrorTexts() {
		let errors: [LatestError] = [.githubRateLimited(resetDate: Date()), .githubRateLimited(resetDate: nil), .githubNoRelease(repository: "example/tool"), .githubUnreachable, .githubVersionUnusable(tag: "x")]
		for error in errors {
			XCTAssertFalse(error.localizedDescription.isEmpty)
			XCTAssertFalse((error.failureReason ?? "").isEmpty)
			XCTAssertTrue(error.isGitHubError)
			XCTAssertFalse(UpdateCheckCoordinator.isExpectedNonResult(error))
		}
		XCTAssertTrue(LatestError.githubNoRelease(repository: "example/tool").failureReason?.contains("example/tool") == true)
		XCTAssertTrue(LatestError.githubVersionUnusable(tag: "nightly").failureReason?.contains("nightly") == true)
	}
}

private extension Result {
	var failureValue: Failure? {
		if case .failure(let error) = self { return error }
		return nil
	}
}

// MARK: - Client

final class GitHubReleaseClientTests: XCTestCase {
	private var defaults: UserDefaults!
	private var cache: GitHubReleaseCache!
	private var clock = Date(timeIntervalSince1970: 1_800_000_000)
	private var client: GitHubReleaseClient!

	override func setUp() {
		super.setUp()
		StubURLProtocol.reset()
		defaults = UserDefaults(suiteName: "ManualSourceTests.\(UUID().uuidString)")!
		cache = GitHubReleaseCache(defaults: defaults)
		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [StubURLProtocol.self]
		clock = Date(timeIntervalSince1970: 1_800_000_000)
		client = GitHubReleaseClient(session: URLSession(configuration: configuration), now: { [unowned self] in self.clock }, cache: cache)
	}

	override func tearDown() {
		StubURLProtocol.reset()
		super.tearDown()
	}

	/// Loads synchronously.
	private func load() -> Result<GitHubRelease, LatestError> {
		let done = expectation(description: "loaded")
		var result: Result<GitHubRelease, LatestError>!
		client.latestRelease(for: repo) {
			result = $0
			done.fulfill()
		}
		wait(for: [done], timeout: 5)
		return result
	}

	private func answer(_ answer: StubURLProtocol.Answer) {
		StubURLProtocol.handler = { _ in answer }
	}

	private var ok: StubURLProtocol.Answer {
		.init(status: 200, headers: ["ETag": "\"abc\""], body: releaseJSON())
	}

	func testSuccessfulFetchSendsExpectedHeadersAndCaches() throws {
		answer(ok)
		let release = try load().get()
		XCTAssertEqual(release.tag, "v2.0.0")

		let request = try XCTUnwrap(StubURLProtocol.recorded.first)
		XCTAssertEqual(request.url, repo.latestReleaseAPIURL)
		XCTAssertEqual(request.httpMethod, "GET")
		XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github.html+json")
		XCTAssertEqual(request.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2022-11-28")
		XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Tidemark")
		XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
		XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
		XCTAssertEqual(cache.entry(for: repo)?.etag, "\"abc\"")
	}

	func testFreshCacheMakesNoRequest() throws {
		answer(ok)
		_ = try load().get()
		clock.addTimeInterval(29 * 60)
		XCTAssertEqual(try load().get().tag, "v2.0.0")
		XCTAssertEqual(StubURLProtocol.recorded.count, 1)
	}

	func testExpiredCacheSendsETagAndNotModifiedUsesCache() throws {
		answer(ok)
		_ = try load().get()
		clock.addTimeInterval(31 * 60)
		answer(.init(status: 304))
		XCTAssertEqual(try load().get().tag, "v2.0.0")

		let requests = StubURLProtocol.recorded
		XCTAssertEqual(requests.count, 2)
		XCTAssertEqual(requests[1].value(forHTTPHeaderField: "If-None-Match"), "\"abc\"")
		// The 304 made the entry fresh again.
		XCTAssertEqual(cache.entry(for: repo)?.fetchedAt, clock)
		_ = try load().get()
		XCTAssertEqual(StubURLProtocol.recorded.count, 2)
	}

	func testNewerReleaseReplacesCache() throws {
		answer(ok)
		_ = try load().get()
		clock.addTimeInterval(3600)
		answer(.init(status: 200, headers: ["ETag": "\"def\""], body: releaseJSON(tag: "v3.0.0")))
		XCTAssertEqual(try load().get().tag, "v3.0.0")
		XCTAssertEqual(cache.entry(for: repo)?.etag, "\"def\"")
	}

	func testNotFoundRemovesCacheAndReportsNoRelease() throws {
		answer(ok)
		_ = try load().get()
		clock.addTimeInterval(3600)
		answer(.init(status: 404))
		XCTAssertEqual(load().failureValue, .githubNoRelease(repository: "example/tool"))
		XCTAssertNil(cache.entry(for: repo))
	}

	func testRateLimitStopsRequestsUntilReset() throws {
		let reset = clock.addingTimeInterval(1800)
		answer(.init(status: 403, headers: ["x-ratelimit-remaining": "0", "x-ratelimit-reset": String(Int(reset.timeIntervalSince1970))]))
		XCTAssertEqual(load().failureValue, .githubRateLimited(resetDate: reset))
		XCTAssertEqual(cache.rateLimitedUntil, reset)
		XCTAssertEqual(StubURLProtocol.recorded.count, 1)

		// No new request while limited.
		clock.addTimeInterval(600)
		XCTAssertEqual(load().failureValue, .githubRateLimited(resetDate: reset))
		XCTAssertEqual(StubURLProtocol.recorded.count, 1)

		// After the reset it asks again.
		clock = reset.addingTimeInterval(1)
		answer(ok)
		XCTAssertEqual(try load().get().tag, "v2.0.0")
		XCTAssertEqual(StubURLProtocol.recorded.count, 2)
	}

	func testRateLimitWithoutResetHeaderWaitsAnHour() {
		answer(.init(status: 403, headers: ["x-ratelimit-remaining": "0"]))
		_ = load()
		XCTAssertEqual(cache.rateLimitedUntil, clock.addingTimeInterval(3600))
	}

	func testRateLimitReturnsCachedReleaseIfThereIsOne() throws {
		answer(ok)
		_ = try load().get()
		clock.addTimeInterval(3600)
		answer(.init(status: 429, headers: ["Retry-After": "120"]))
		XCTAssertEqual(try load().get().tag, "v2.0.0")
		XCTAssertEqual(cache.rateLimitedUntil, clock.addingTimeInterval(120))
		clock.addTimeInterval(60)
		XCTAssertEqual(try load().get().tag, "v2.0.0")
		XCTAssertEqual(StubURLProtocol.recorded.count, 2)
	}

	func testSecondaryLimitUsesRetryAfter() {
		answer(.init(status: 403, headers: ["Retry-After": "90"]))
		XCTAssertEqual(load().failureValue, .githubRateLimited(resetDate: clock.addingTimeInterval(90)))
	}

	func testPlainForbiddenIsNotARateLimit() {
		answer(.init(status: 403))
		XCTAssertEqual(load().failureValue, .githubUnreachable)
		XCTAssertNil(cache.rateLimitedUntil)
	}

	func testTransportErrorWithAndWithoutCache() throws {
		answer(.init(error: URLError(.notConnectedToInternet)))
		XCTAssertEqual(load().failureValue, .githubUnreachable)

		answer(ok)
		_ = try load().get()
		clock.addTimeInterval(3600)
		answer(.init(error: URLError(.timedOut)))
		XCTAssertEqual(try load().get().tag, "v2.0.0")
	}

	func testServerErrorFallsBackToCache() throws {
		answer(.init(status: 503))
		XCTAssertEqual(load().failureValue, .githubUnreachable)
		answer(ok)
		_ = try load().get()
		clock.addTimeInterval(3600)
		answer(.init(status: 500))
		XCTAssertEqual(try load().get().tag, "v2.0.0")
	}

	func testMalformedJSON() throws {
		answer(.init(status: 200, body: Data("<html>".utf8)))
		XCTAssertEqual(load().failureValue, .githubUnreachable)
		XCTAssertNil(cache.entry(for: repo))

		answer(ok)
		_ = try load().get()
		clock.addTimeInterval(3600)
		answer(.init(status: 200, body: Data("garbage".utf8)))
		XCTAssertEqual(try load().get().tag, "v2.0.0")
	}

	func testDraftAndPrereleaseAreNoRelease() {
		answer(.init(status: 200, body: releaseJSON(draft: true)))
		XCTAssertEqual(load().failureValue, .githubNoRelease(repository: "example/tool"))
		answer(.init(status: 200, body: releaseJSON(prerelease: true)))
		XCTAssertEqual(load().failureValue, .githubNoRelease(repository: "example/tool"))
		XCTAssertNil(cache.entry(for: repo))
	}

	func testCacheKeyIgnoresCase() throws {
		answer(ok)
		_ = try load().get()
		XCTAssertNotNil(cache.entry(for: GitHubRepository(owner: "Example", name: "Tool")))
	}

	func testOperationReportsUpdateAndErrors() {
		answer(ok)
		let found = expectation(description: "update")
		let operation = GitHubReleaseCheckerOperation(with: bundle(), gitHubRepository: repo, client: client) { result in
			if case .success(let update) = result {
				XCTAssertEqual(update.source, .github)
				XCTAssertTrue(update.updateAvailable)
			} else {
				XCTFail("Expected an update")
			}
			found.fulfill()
		}
		OperationQueue().addOperation(operation)
		wait(for: [found], timeout: 5)

		answer(.init(status: 404))
		clock.addTimeInterval(3600)
		let failed = expectation(description: "failure")
		let second = GitHubReleaseCheckerOperation(with: bundle(), gitHubRepository: repo, client: client) { result in
			XCTAssertEqual(result.failureValue as? LatestError, .githubNoRelease(repository: "example/tool"))
			failed.fulfill()
		}
		OperationQueue().addOperation(second)
		wait(for: [failed], timeout: 5)
	}
}
