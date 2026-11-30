//
//  UpdateRepository.swift
//  Latest
//
//  Created by Max Langer on 01.10.23.
//  Copyright © 2023 Max Langer. All rights reserved.
//

import AppKit
import os

/// User defaults key for storing the last cache update date.
private let UpdateDateKey = "UpdateDateKey"

/// A storage that fetches update information from an online source.
///
/// Can be asked for update version information for a given application bundle.
class UpdateRepository {
	
	/// Duration after which the cache will be invalidated. (1 hour in seconds)
	private static let cacheInvalidationDuration: Double = 1 * 60 * 60
	
	/// Queue on which requests will be handled.
	private var queue = DispatchQueue(label: "repositoryQueue")

	// MARK: - Init
	
	let fetchCompletedGroup = DispatchGroup()
	
	private init() {
		unsupportedBundleIdentifiers = []
		fetchCompletedGroup.enter()
		fetchCompletedGroup.notify(queue: .main) { [weak self] in
			self?.finalize()
		}
	}
	
	/// Creates a repository from the given entries without fetching anything. Used for testing.
	init(entries: [Entry]) {
		self.entries = entries
		self.entriesByIdentifier = Self.index(entries)
		self.entriesByName = Self.indexByName(entries)
		self.unsupportedBundleIdentifiers = []
		self.pendingRequests = nil
		stateLock.lock()
		repositoryLoaded = true
		stateLock.unlock()
	}

	/// Returns a new repository with up to date update information.
	static func newRepository() -> UpdateRepository {
		let repository = UpdateRepository()
		repository.load()
		repository.fetchCompletedGroup.leave()
		
		return repository
	}
	
	
	// MARK: - Accessors
	
	/// Returns update information for the given bundle.
	func updateInfo(for bundle: App.Bundle, handler: @escaping (_ bundle: App.Bundle, _ version: Version?, _ minimumOSVersion: OperatingSystemVersion?, _ homepage: URL?, _ downloadURL: URL?, _ token: String?) -> Void) {
		let checkApp = { [weak self] in
			guard let self, let entry = self.entry(for: bundle) else {
				handler(bundle, nil, nil, nil, nil, nil)
				return
			}
			
			return handler(bundle, entry.version, entry.minimumOSVersion, entry.homepage, entry.downloadURL, entry.token)
		}
		
		/// Entries are still being fetched, add the request to the queue.
		queue.async { [weak self] in
			guard let self else { return }
			
			if self.pendingRequests != nil {
				self.pendingRequests?.append(checkApp)
			} else {
				checkApp()
			}
		}
	}
	
	/// List of entries stored within the repository.
	private var entries = [Entry]() {
		didSet {
			entriesByIdentifier = Self.index(entries)
			entriesByName = Self.indexByName(entries)
		}
	}

	private let stateLock = NSLock()
	private var repositoryLoaded = false

	/// Whether usable repository data was loaded from the network, cache, or test fixture.
	var isAvailable: Bool {
		stateLock.lock()
		defer { stateLock.unlock() }
		return repositoryLoaded
	}

	/// The entries by lowercased bundle identifier, so matching by identifier does not scan every cask for every app.
	private var entriesByIdentifier = [String: [Entry]]()

	private static func index(_ entries: [Entry]) -> [String: [Entry]] {
		var index = [String: [Entry]]()
		for entry in entries {
			for identifier in entry.bundleIdentifiers {
				index[identifier.lowercased(), default: []].append(entry)
			}
		}
		return index
	}
	
	/// The entries by lowercased app name (for example "telegram.app"), in the order of `entries`.
	///
	/// Built once when the entries are set, so looking up an app does not compare its name with the names of
	/// every cask (about 7,900) for every app of every scan.
	private var entriesByName = [String: [Entry]]()

	private static func indexByName(_ entries: [Entry]) -> [String: [Entry]] {
		var index = [String: [Entry]]()
		for entry in entries {
			// A cask listing the same name twice (or in different case) must still count as one candidate.
			for name in Set(entry.names.map { $0.lowercased() }) {
				index[name, default: []].append(entry)
			}
		}
		return index
	}

	/// A list of requests being performed while the repository was still fetching data.
	///
	/// It also acts as a flag for whether initialization finished. The array is initialized when the repository is created. It will be set to nil once `finalize()` is being called.
	private var pendingRequests: [() -> Void]? = []
	
	/// A set of bundle identifiers for which update checking is currently not supported.
	private var unsupportedBundleIdentifiers: Set<String>!
	
	/// Sets the given entries and performs pending requests.
	///
	/// Calling it more than once is harmless: only the first call has an effect.
	func finalize() {
		queue.async { [weak self] in
			guard let self else { return }
			guard let pendingRequests else { return }
			
			// Perform any pending requests
			pendingRequests.forEach { request in
				request()
			}
			
			// Mark repository as loaded.
			self.pendingRequests = nil
		}
	}
	
	/// Returns a repository entry for the given name, if available.
	func entry(for bundle: App.Bundle) -> Entry? {
		// Don't return an entry for unsupported apps
		guard !unsupportedBundleIdentifiers.contains(bundle.bundleIdentifier) else { return nil }
		
		// Finding the correct entry is not trivial as there is no bundle identifier stored in an entry. We have a list of app names (could be ambiguous) and a list of bundle identifier guesses.
		// However, both app names and bundle identifiers may occur in more than one entry:
		// - App Names: Might occur multiple times for similar apps (Telegram.app for Desktop vs. Telegram.app for Mac)
		// - Bundle Identifiers: Might occur multiple times for apps in bundles (com.microsoft.word in Word.app and Office bundle)
		//
		// Strategy: Find all entries that point to the given app name. If only one entry comes up, return that. Otherwise, try to match bundle identifiers to narrow it down.
		let name = bundle.fileURL.lastPathComponent.lowercased()
		var possibleEntries = entriesByName[name] ?? []
		
		guard !possibleEntries.isEmpty else { return fallbackEntry(for: bundle) }
		if possibleEntries.count == 1 {
			return possibleEntries.first.flatMap { isPlausible($0, for: bundle) ? $0 : fallbackEntry(for: bundle) }
		}
		
		// Match bundle identifier
		possibleEntries = possibleEntries.filter { entry in
			entry.bundleIdentifiers.contains(bundle.bundleIdentifier)
		}
		
		// Only return an entry if we fixed the disambiguation
		return (possibleEntries.count == 1 ? possibleEntries.first : fallbackEntry(for: bundle))
	}

	/// Whether a cask that matched by app name is plausibly the same product as the bundle.
	///
	/// Generic file names ("Studio.app") exist in many unrelated casks. A match is rejected if the cask lists bundle identifiers that share neither the exact identifier nor the vendor with the app, unless the cask's token or display name equals the app's name.
	private func isPlausible(_ entry: Entry, for bundle: App.Bundle) -> Bool {
		let identifier = bundle.bundleIdentifier.lowercased()
		let known = entry.bundleIdentifiers.map { $0.lowercased() }
		guard !identifier.isEmpty, !known.isEmpty, !known.contains(identifier) else { return true }

		let vendor = identifier.split(separator: ".").prefix(2).joined(separator: ".")
		if known.contains(where: { $0.split(separator: ".").prefix(2).joined(separator: ".") == vendor }) {
			return true
		}

		let appName = Self.normalize(bundle.fileURL.lastPathComponent)
		return Self.normalize(entry.token) == appName || entry.displayNames.contains { Self.normalize($0) == appName }
	}

	/// Lowercased alphanumeric form of a name, used to compare names loosely.
	private static func normalize(_ name: String) -> String {
		var name = name.lowercased()
		if name.hasSuffix(".app") { name.removeLast(4) }
		return String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
	}

	/// Finds an entry for apps whose file name does not appear in the cask data.
	///
	/// A cask is only accepted if its cleanup metadata lists the app's bundle identifier *and* its token or display name resembles the app's name. Either signal alone produces false positives (identifiers are shared between suites, names between unrelated apps), and a wrong match would update the wrong app.
	private func fallbackEntry(for bundle: App.Bundle) -> Entry? {
		let identifier = bundle.bundleIdentifier.lowercased()
		guard !identifier.isEmpty, !identifier.hasPrefix("com.apple.") else { return nil }

		let appName = Self.normalize(bundle.fileURL.lastPathComponent)
		guard appName.count >= 4 else { return nil }

		func resembles(_ candidate: String) -> Bool {
			let candidate = Self.normalize(candidate)
			guard candidate.count >= 4 else { return false }
			return appName.contains(candidate) || candidate.contains(appName)
		}

		let candidates = (entriesByIdentifier[identifier] ?? []).filter { entry in
			resembles(entry.token) || entry.displayNames.contains(where: resembles)
		}
		guard candidates.count > 1 else { return candidates.first }

		// Prefer an exact name match.
		let exact = candidates.filter { entry in
			Self.normalize(entry.token) == appName || entry.displayNames.contains { Self.normalize($0) == appName }
		}
		if exact.count == 1 { return exact.first }

		// Otherwise prefer the base cask over its variants ("zoom" over "zoom-for-it-admins").
		guard let base = candidates.min(by: { $0.token.count < $1.token.count }) else { return nil }
		let isBase = candidates.allSatisfy { $0.token == base.token || $0.token.hasPrefix(base.token + "-") }
		return isBase ? base : nil
	}
	
	
	// MARK: - Cache Handling
	
	/// The timeout for a single network request while loading repository data.
	static let requestTimeout: TimeInterval = 30

	/// The timeout for an entire download. The Homebrew cask list is about 20 MB.
	static let resourceTimeout: TimeInterval = 120

	/// The session configuration used for loading repository data. `.default` would wait up to a week.
	static func makeSessionConfiguration() -> URLSessionConfiguration {
		let configuration = URLSessionConfiguration.default
		configuration.timeoutIntervalForRequest = requestTimeout
		configuration.timeoutIntervalForResource = resourceTimeout
		// The repository keeps its own cache file. A second 20 MB copy in URLCache is not needed.
		configuration.urlCache = nil
		configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
		return configuration
	}

	/// Loads the repository data.
	private func load() {
		// Captured strongly, so leaving never depends on the lifetime of the repository.
		let group = self.fetchCompletedGroup
		RemoteURL.allCases.forEach { urlType in
			group.enter()
			let leave = OnceAction { group.leave() }
			
			// Completes the load of one URL: processes the data, falls back to the cache and leaves the group.
			@discardableResult
			func handle(_ data: Data?, in repository: UpdateRepository?) -> Bool {
				defer { leave.perform() }
				guard let repository else { return false }
				
				var success = false
				if let data {
					success = repository.process(data, for: urlType)
				}
				if !success, let cacheURL = urlType.cacheURL, let cachedData = try? Data(contentsOf: cacheURL) {
					_ = repository.process(cachedData, for: urlType)
				}
				return success
			}
			
			// Check for valid cache file
			let timeInterval = UserDefaults.standard.double(forKey: urlType.userDefaultsKey) as TimeInterval
			if timeInterval > 0, timeInterval.distance(to: Date.timeIntervalSinceReferenceDate) < Self.cacheInvalidationDuration,
			   let cacheURL = urlType.cacheURL, let data = try? Data(contentsOf: cacheURL)  {
				handle(data, in: self)
				return
			}
			
			// Fetch data from server. With a cache file, the server only sends data that changed since.
			let hasCache = urlType.cacheURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
			let validators = hasCache ? CacheValidators.stored(for: urlType.rawValue) : nil
			let request = Self.request(for: urlType.url, validators: validators)
			let session = URLSession(configuration: Self.makeSessionConfiguration())
			let task = session.dataTask(with: request) { [weak self] data, response, error in
				defer { session.finishTasksAndInvalidate() }

				switch Self.fetchResult(data: data, response: response, error: error) {
				case .notModified:
					// The cached data is still current.
					let cachedData = urlType.cacheURL.flatMap { try? Data(contentsOf: $0) }
					if handle(cachedData, in: self) {
						UserDefaults.standard.setValue(Date.timeIntervalSinceReferenceDate, forKey: urlType.userDefaultsKey)
					} else {
						// The cache is unusable, so the next request must download everything again.
						CacheValidators.remove(for: urlType.rawValue)
					}

				case .data(let data):
					// Store only remote data that parsed successfully.
					if handle(data, in: self) {
						Self.store(data, validators: CacheValidators(response: response), for: urlType)
					}

				case .failed:
					// Errors and timeouts fall back to the bundled data and then the cache.
					handle(urlType.fallbackData, in: self)
				}
			}
			task.resume()

		}
	}
	
	/// The headers a server uses to tell whether cached data is still current.
	struct CacheValidators: Equatable {
		let entityTag: String?
		let lastModified: String?

		init(entityTag: String?, lastModified: String?) {
			self.entityTag = entityTag
			self.lastModified = lastModified
		}

		/// Reads the validators from a response. Returns nil if the server sent none.
		init?(response: URLResponse?) {
			guard let response = response as? HTTPURLResponse else { return nil }
			let entityTag = response.value(forHTTPHeaderField: "ETag")
			let lastModified = response.value(forHTTPHeaderField: "Last-Modified")
			guard entityTag != nil || lastModified != nil else { return nil }
			self.init(entityTag: entityTag, lastModified: lastModified)
		}

		private static func entityTagKey(_ name: String) -> String { name + "ETagKey" }
		private static func lastModifiedKey(_ name: String) -> String { name + "LastModifiedKey" }

		static func stored(for name: String, in defaults: UserDefaults = .standard) -> CacheValidators? {
			let validators = CacheValidators(entityTag: defaults.string(forKey: entityTagKey(name)), lastModified: defaults.string(forKey: lastModifiedKey(name)))
			return validators.entityTag == nil && validators.lastModified == nil ? nil : validators
		}

		func store(for name: String, in defaults: UserDefaults = .standard) {
			defaults.set(entityTag, forKey: Self.entityTagKey(name))
			defaults.set(lastModified, forKey: Self.lastModifiedKey(name))
		}

		static func remove(for name: String, in defaults: UserDefaults = .standard) {
			defaults.removeObject(forKey: entityTagKey(name))
			defaults.removeObject(forKey: lastModifiedKey(name))
		}
	}

	/// What a repository request returned.
	enum FetchResult: Equatable {
		/// The server confirmed that the cached data is current.
		case notModified
		/// The server sent new data.
		case data(Data)
		/// The request failed or returned an error page.
		case failed
	}

	/// Builds the request, asking only for changed data if validators are known.
	///
	/// The request bypasses URLSession's own cache, so the repository's cache file is the only copy.
	static func request(for url: URL, validators: CacheValidators?) -> URLRequest {
		var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: requestTimeout)
		if let entityTag = validators?.entityTag {
			request.setValue(entityTag, forHTTPHeaderField: "If-None-Match")
		}
		if let lastModified = validators?.lastModified {
			request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
		}
		return request
	}

	static func fetchResult(data: Data?, response: URLResponse?, error: Error?) -> FetchResult {
		guard error == nil else { return .failed }
		if let response = response as? HTTPURLResponse {
			if response.statusCode == 304 { return .notModified }
			guard (200..<300).contains(response.statusCode) else { return .failed }
		}
		guard let data, !data.isEmpty else { return .failed }
		return .data(data)
	}

	/// Writes data that parsed successfully to the cache, together with its validators.
	private static func store(_ data: Data, validators: CacheValidators?, for urlType: RemoteURL) {
		guard let cacheURL = urlType.cacheURL else { return }
		do {
			try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			try data.write(to: cacheURL, options: .atomic)
			UserDefaults.standard.setValue(Date.timeIntervalSinceReferenceDate, forKey: urlType.userDefaultsKey)
			if let validators {
				validators.store(for: urlType.rawValue)
			} else {
				CacheValidators.remove(for: urlType.rawValue)
			}
		} catch {
			// Without a cache file the next scan downloads the data again: slower, but correct.
			CacheValidators.remove(for: urlType.rawValue)
			Logger.update.error("Could not cache \(urlType.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
		}
	}

	/// Parses remote data and reports whether it was usable.
	private func process(_ data: Data, for urlType: RemoteURL) -> Bool {
		switch urlType {
		case .repository:
			return parse(data)
		case .unsupportedApps:
			return loadUnsupportedApps(from: data)
		}
	}

	/// Parses the given repository data and finishes loading.
	@discardableResult
	private func parse(_ repositoryData: Data) -> Bool {
		do {
			let entries = try Self.parseEntries(from: repositoryData)

			stateLock.lock()
			repositoryLoaded = true
			stateLock.unlock()

			// Entries without app artifacts can still match through their identifiers and display names.
			self.entries = entries
			return true
		} catch {
			Logger.update.error("Could not parse Homebrew cask list: \(String(describing: error), privacy: .public)")
			return false
		}
	}

	/// The repository data contained no usable cask.
	struct NoUsableEntriesError: Error {
		let failedEntries: Int
	}

	/// How many decoding failures are written to the log for one parse.
	private static let loggedFailureLimit = 3

	static func parseEntries(from data: Data) throws -> [Entry] {
		let decoded = try JSONDecoder().decode([FailableDecodable<Entry>].self, from: data)
		let entries = decoded.compactMap(\.base)
		let failures = decoded.compactMap(\.error)

		// A changed cask format would otherwise silently drop every Homebrew match.
		for error in failures.prefix(loggedFailureLimit) {
			Logger.update.error("Could not decode cask entry: \(String(describing: error), privacy: .public)")
		}
		if failures.count > loggedFailureLimit {
			Logger.update.error("Could not decode \(failures.count - loggedFailureLimit, privacy: .public) more cask entries")
		}

		// The Homebrew cask list is never empty, so an empty result means the data is unusable.
		guard !entries.isEmpty else {
			throw NoUsableEntriesError(failedEntries: failures.count)
		}
		return entries
	}

	@discardableResult
	private func loadUnsupportedApps(from data: Data) -> Bool {
		if let propertyList = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] {
			unsupportedBundleIdentifiers = Set(propertyList)
			return true
		}

		guard let fallback = RemoteURL.unsupportedApps.fallbackData,
			  let propertyList = try? PropertyListSerialization.propertyList(from: fallback, format: nil) as? [String] else {
			return false
		}
		unsupportedBundleIdentifiers = Set(propertyList)
		return true
	}

	
	// MARK: - Repository URL
	
	private enum RemoteURL: String, CaseIterable {
		
		/// The URL update information is being fetched from.
		case repository = "RepositoryCache"
		
		/// Duration after which the cache will be invalidated. (1 hour in seconds)
		case unsupportedApps = "UnsupportedApps"
		
		/// The actual remote URL the information can be fetched from.
		var url: URL {
			let urlString = switch self {
			case .repository:
				"https://formulae.brew.sh/api/cask.json"
			case .unsupportedApps:
				"https://raw.githubusercontent.com/tnalbant/tidemark/main/Latest/Resources/ExcludedAppIdentifiers.plist"
			}
			
			return URL(string: urlString)!
		}
		
		/// The URL where the cached data will be stored.
		var cacheURL: URL? {
			let name = rawValue
			let pathExtension = switch self {
			case .repository:
				"json"
			case .unsupportedApps:
				"plist"
			}
			
			return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
				.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.tnalbant.Tidemark")
				.appendingPathComponent(name).appendingPathExtension(pathExtension)
		}
		
		/// Possible fallback data within the binary if the remote content could not be fetched.
		var fallbackData: Data? {
			switch self {
			case .repository:
				return nil
			case .unsupportedApps:
				return try? Data(contentsOf: Bundle.main.url(forResource: "ExcludedAppIdentifiers", withExtension: "plist")!)
			}
		}
		
		/// The user defaults key used for storing the cache access information.
		var userDefaultsKey: String {
			rawValue + UpdateDateKey
		}
		
	}

}

/// Runs an action at most once, no matter how often or from where `perform()` is called.
final class OnceAction: @unchecked Sendable {
	private let lock = NSLock()
	private var action: (() -> Void)?

	init(_ action: @escaping () -> Void) {
		self.action = action
	}

	func perform() {
		lock.lock()
		let action = self.action
		self.action = nil
		lock.unlock()
		action?()
	}
}
