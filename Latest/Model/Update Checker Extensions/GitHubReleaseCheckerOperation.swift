//
//  GitHubReleaseCheckerOperation.swift
//  Latest
//

import Cocoa
import os

private let GitHubReleaseCacheKey = "GitHubReleaseCacheKey"
private let GitHubRateLimitedUntilKey = "GitHubRateLimitedUntilKey"

/// Checks apps the user attached a GitHub repository to.
///
/// The latest stable release of the repository is compared with the installed version. The update only opens the
/// release page; nothing is downloaded or installed. The operation is never chosen by looking at the app: the
/// coordinator picks it when a manual source exists.
class GitHubReleaseCheckerOperation: StatefulOperation, UpdateCheckerOperation, @unchecked Sendable {

	static var sourceType: App.Source {
		return .github
	}

	static func canPerformUpdateCheck(forAppAt url: URL) -> Bool {
		return false
	}

	/// The bundle to be checked for updates.
	private let app: App.Bundle

	/// The repository the user attached.
	private let gitHubRepository: GitHubRepository?

	private let client: GitHubReleaseClient

	/// The update found during the checking operation.
	fileprivate var update: App.Update?

	init(with bundle: App.Bundle, gitHubRepository: GitHubRepository?, client: GitHubReleaseClient = .shared, completionBlock: @escaping UpdateCheckerCompletionBlock) {
		self.app = bundle
		self.gitHubRepository = gitHubRepository
		self.client = client

		super.init()

		self.completionBlock = {
			if let update = self.update {
				completionBlock(.success(update))
			} else {
				completionBlock(.failure(self.error ?? LatestError.updateInfoUnavailable))
			}
		}
	}

	required convenience init(with bundle: App.Bundle, repository: UpdateRepository?, completionBlock: @escaping UpdateCheckerCompletionBlock) {
		self.init(with: bundle, gitHubRepository: ManualSources.repository(for: bundle.bundleIdentifier), completionBlock: completionBlock)
	}


	// MARK: - Operation

	override func execute() {
		guard let gitHubRepository else {
			self.finish(with: LatestError.updateInfoUnavailable)
			return
		}

		self.client.latestRelease(for: gitHubRepository) { [weak self] result in
			guard let self else { return }

			guard !self.isCancelled else {
				self.finish()
				return
			}

			switch result {
			case .success(let release):
				switch Self.makeUpdate(for: self.app, release: release, repository: gitHubRepository) {
				case .success(let update):
					self.update = update
					self.finish()
				case .failure(let error):
					self.finish(with: error)
				}
			case .failure(let error):
				self.finish(with: error)
			}
		}
	}


	// MARK: - Update

	/// The largest release body that is kept.
	static let maxBodyLength = 256 * 1024

	/// The version a release tag stands for, or `nil` if the tag does not start with a number.
	///
	/// A single leading `v` is dropped when a digit follows it.
	static func version(fromTag tag: String) -> Version? {
		var cleaned = tag.trimmingCharacters(in: .whitespacesAndNewlines)
		if let first = cleaned.first, first == "v" || first == "V", cleaned.dropFirst().first?.isASCII == true, cleaned.dropFirst().first?.isNumber == true {
			cleaned.removeFirst()
		}
		guard cleaned.first?.isASCII == true, cleaned.first?.isNumber == true else { return nil }
		return Version(versionNumber: cleaned, buildNumber: nil)
	}

	/// The page that shows the release. GitHub's own address is used when it is sane, otherwise one is built from the tag.
	static func releasePageURL(for release: GitHubRelease, repository: GitHubRepository) -> URL {
		if let url = URL(string: release.htmlURL), url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com" {
			return url
		}
		let tag = release.tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? release.tag
		return URL(string: "\(repository.pageURL.absoluteString)/releases/tag/\(tag)") ?? repository.pageURL
	}

	/// Where the release notes come from: GitHub's rendering of the release text, or the repository's release feed.
	static func releaseNotes(for release: GitHubRelease, repository: GitHubRepository) -> App.Update.ReleaseNotes {
		if let body = release.bodyHTML, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			return .html(string: body)
		}
		return .url(url: repository.pageURL.appendingPathComponent("releases.atom"))
	}

	/// Builds the update for a release, or tells why the release cannot be compared.
	static func makeUpdate(for app: App.Bundle, release: GitHubRelease, repository: GitHubRepository) -> Result<App.Update, LatestError> {
		guard let version = Self.version(fromTag: release.tag),
			  !Version.schemesAreIncompatible(installed: app.version, remote: version) else {
			Logger.update.notice("Ignoring GitHub release of \(app.name, privacy: .public): tag \(release.tag, privacy: .public) cannot be compared")
			return .failure(.githubVersionUnusable(tag: release.tag))
		}

		let page = Self.releasePageURL(for: release, repository: repository)
		let update = App.Update(app: app, remoteVersion: version, minimumOSVersion: nil, source: .github, date: release.publishedAt, releaseNotes: Self.releaseNotes(for: release, repository: repository), updateAction: .external(label: "GitHub", block: { _ in
			NSWorkspace.shared.open(page)
		}))
		return .success(update)
	}
}


// MARK: - Release

/// The parts of a GitHub release Tidemark uses.
struct GitHubRelease: Equatable {
	let tag: String
	let htmlURL: String
	let bodyHTML: String?
	let publishedAt: Date?

	private struct Payload: Decodable {
		let tag_name: String
		let html_url: String?
		let body_html: String?
		let published_at: String?
		let draft: Bool?
		let prerelease: Bool?
	}

	/// Reads a release from the API answer. Drafts and pre-releases are not releases, so they yield `nil`.
	static func parse(_ data: Data) -> GitHubRelease? {
		guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
			  payload.draft != true, payload.prerelease != true else {
			return nil
		}

		var body = payload.body_html
		if let text = body, text.utf8.count > GitHubReleaseCheckerOperation.maxBodyLength {
			body = String(decoding: text.utf8.prefix(GitHubReleaseCheckerOperation.maxBodyLength), as: UTF8.self)
		}

		let date = payload.published_at.flatMap { ISO8601DateFormatter().date(from: $0) }
		return GitHubRelease(tag: payload.tag_name, htmlURL: payload.html_url ?? "", bodyHTML: body, publishedAt: date)
	}

	/// Whether the answer is a draft or a pre-release rather than garbage.
	fileprivate static func isDraftOrPrerelease(_ data: Data) -> Bool {
		guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
		return object["draft"] as? Bool == true || object["prerelease"] as? Bool == true
	}
}


// MARK: - Cache

/// What is remembered about the latest release of one repository.
struct GitHubReleaseCacheEntry: Codable, Equatable {
	var etag: String?
	var fetchedAt: Date
	var tag: String
	var htmlURL: String
	var bodyHTML: String?
	var publishedAt: Date?

	var release: GitHubRelease {
		GitHubRelease(tag: tag, htmlURL: htmlURL, bodyHTML: bodyHTML, publishedAt: publishedAt)
	}
}

/// Remembers releases and the time until which GitHub asked for no more requests.
final class GitHubReleaseCache: @unchecked Sendable {

	static let shared = GitHubReleaseCache()

	private let defaults: UserDefaults
	private let lock = NSLock()

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	private func key(for repository: GitHubRepository) -> String {
		repository.slug.lowercased()
	}

	/// Must be called with the lock held.
	private func entries() -> [String: GitHubReleaseCacheEntry] {
		guard let data = defaults.data(forKey: GitHubReleaseCacheKey) else { return [:] }
		return (try? JSONDecoder().decode([String: GitHubReleaseCacheEntry].self, from: data)) ?? [:]
	}

	/// Must be called with the lock held.
	private func write(_ entries: [String: GitHubReleaseCacheEntry]) {
		if let data = try? JSONEncoder().encode(entries) {
			defaults.set(data, forKey: GitHubReleaseCacheKey)
		}
	}

	func entry(for repository: GitHubRepository) -> GitHubReleaseCacheEntry? {
		lock.lock()
		defer { lock.unlock() }
		return entries()[key(for: repository)]
	}

	func set(_ entry: GitHubReleaseCacheEntry?, for repository: GitHubRepository) {
		lock.lock()
		defer { lock.unlock() }
		var values = entries()
		values[key(for: repository)] = entry
		write(values)
	}

	/// The time until which no request is made, or `nil`.
	var rateLimitedUntil: Date? {
		get {
			lock.lock()
			defer { lock.unlock() }
			guard defaults.object(forKey: GitHubRateLimitedUntilKey) != nil else { return nil }
			return Date(timeIntervalSinceReferenceDate: defaults.double(forKey: GitHubRateLimitedUntilKey))
		}
		set {
			lock.lock()
			defer { lock.unlock() }
			if let newValue {
				defaults.set(newValue.timeIntervalSinceReferenceDate, forKey: GitHubRateLimitedUntilKey)
			} else {
				defaults.removeObject(forKey: GitHubRateLimitedUntilKey)
			}
		}
	}
}


// MARK: - Client

/// Loads the latest release of a repository from the GitHub API, politely.
///
/// A release that was fetched less than half an hour ago is reused without a request, because even answers of
/// "not modified" count against the limit of 60 requests per hour without an account. When GitHub says the limit is
/// reached, no request is made until the limit resets.
final class GitHubReleaseClient: @unchecked Sendable {

	/// The client the checks use.
	static let shared = GitHubReleaseClient()

	/// How long a fetched release is reused without asking GitHub again.
	static let cacheLifetime: TimeInterval = 30 * 60

	private let session: URLSession
	private let now: () -> Date
	private let cache: GitHubReleaseCache

	init(session: URLSession = GitHubReleaseClient.makeSession(), now: @escaping () -> Date = { Date() }, cache: GitHubReleaseCache = .shared) {
		self.session = session
		self.now = now
		self.cache = cache
	}

	static func makeSession() -> URLSession {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 15
		configuration.timeoutIntervalForResource = 30
		return URLSession(configuration: configuration)
	}

	/// Passes the latest stable release of the repository to the completion block, on an arbitrary thread.
	func latestRelease(for repository: GitHubRepository, completion: @escaping (Result<GitHubRelease, LatestError>) -> Void) {
		let cached = cache.entry(for: repository)

		if let cached, now().timeIntervalSince(cached.fetchedAt) < Self.cacheLifetime, cached.fetchedAt <= now() {
			completion(.success(cached.release))
			return
		}

		if let until = cache.rateLimitedUntil, until > now() {
			completion(cached.map { .success($0.release) } ?? .failure(.githubRateLimited(resetDate: until)))
			return
		}

		var request = URLRequest(url: repository.latestReleaseAPIURL)
		request.setValue("application/vnd.github.html+json", forHTTPHeaderField: "Accept")
		request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
		request.setValue("Tidemark", forHTTPHeaderField: "User-Agent")
		if let etag = cached?.etag {
			request.setValue(etag, forHTTPHeaderField: "If-None-Match")
		}

		session.dataTask(with: request) { [self] data, response, error in
			completion(self.handle(data: data, response: response, error: error, repository: repository, cached: cached))
		}.resume()
	}

	private func handle(data: Data?, response: URLResponse?, error: Error?, repository: GitHubRepository, cached: GitHubReleaseCacheEntry?) -> Result<GitHubRelease, LatestError> {
		let fallback: () -> Result<GitHubRelease, LatestError> = {
			cached.map { .success($0.release) } ?? .failure(.githubUnreachable)
		}

		guard let response = response as? HTTPURLResponse else {
			Logger.update.notice("GitHub request for \(repository.slug, privacy: .public) failed: \(error?.localizedDescription ?? "no response", privacy: .public)")
			return fallback()
		}

		switch response.statusCode {
		case 200:
			guard let data else { return fallback() }
			guard let release = GitHubRelease.parse(data) else {
				if GitHubRelease.isDraftOrPrerelease(data) {
					cache.set(nil, for: repository)
					return .failure(.githubNoRelease(repository: repository.slug))
				}
				Logger.update.notice("GitHub answer for \(repository.slug, privacy: .public) could not be read")
				return fallback()
			}
			cache.set(GitHubReleaseCacheEntry(etag: response.value(forHTTPHeaderField: "ETag"), fetchedAt: now(), tag: release.tag, htmlURL: release.htmlURL, bodyHTML: release.bodyHTML, publishedAt: release.publishedAt), for: repository)
			return .success(release)

		case 304:
			guard var cached else { return .failure(.githubUnreachable) }
			cached.fetchedAt = now()
			cache.set(cached, for: repository)
			return .success(cached.release)

		case 404:
			cache.set(nil, for: repository)
			return .failure(.githubNoRelease(repository: repository.slug))

		case 403, 429:
			if let until = rateLimitReset(in: response) {
				cache.rateLimitedUntil = until
				Logger.update.notice("GitHub limit reached, no requests until \(until, privacy: .public)")
				return cached.map { .success($0.release) } ?? .failure(.githubRateLimited(resetDate: until))
			}
			return fallback()

		default:
			Logger.update.notice("GitHub answered \(response.statusCode) for \(repository.slug, privacy: .public)")
			return fallback()
		}
	}

	/// When requests are allowed again, if the response says the limit was reached.
	private func rateLimitReset(in response: HTTPURLResponse) -> Date? {
		if let retryAfter = response.value(forHTTPHeaderField: "Retry-After"), let seconds = TimeInterval(retryAfter.trimmingCharacters(in: .whitespaces)) {
			return now().addingTimeInterval(max(seconds, 0))
		}
		let remaining = response.value(forHTTPHeaderField: "X-RateLimit-Remaining")?.trimmingCharacters(in: .whitespaces)
		if remaining == "0" {
			if let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset"), let epoch = TimeInterval(reset.trimmingCharacters(in: .whitespaces)) {
				return Date(timeIntervalSince1970: epoch)
			}
			return now().addingTimeInterval(3600)
		}
		if response.statusCode == 429 {
			return now().addingTimeInterval(3600)
		}
		return nil
	}
}
