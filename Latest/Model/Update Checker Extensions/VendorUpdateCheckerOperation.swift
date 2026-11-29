//
//  VendorUpdateCheckerOperation.swift
//  Latest
//

import Cocoa

/// Checks apps that publish their own update feed.
///
/// Two common mechanisms are supported:
/// - VS Code derivatives expose a JSON update API in `app/product.json`.
/// - Electron apps built with electron-builder ship `app-update.yml`, which points at a YAML feed.
///
/// Both describe the version the app itself would install. This avoids comparing an app against a
/// Homebrew cask that belongs to a different release channel.
class VendorUpdateCheckerOperation: StatefulOperation, UpdateCheckerOperation, @unchecked Sendable {

	static var sourceType: App.Source {
		return .vendor
	}

	static func canPerformUpdateCheck(forAppAt url: URL) -> Bool {
		return VendorUpdateSource(appURL: url) != nil
	}

	/// The platform identifier used by VS Code update endpoints.
	static var platform: String {
		#if arch(arm64)
		return "darwin-arm64"
		#else
		return "darwin"
		#endif
	}

	/// The bundle to be checked for updates.
	private let app: App.Bundle

	/// The feed found inside the app bundle.
	private let source: VendorUpdateSource?

	/// The update fetched during the checking operation.
	fileprivate var update: App.Update?

	private let session: URLSession = {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 15
		configuration.timeoutIntervalForResource = 30
		configuration.httpAdditionalHeaders = ["User-Agent": "Latest"]
		return URLSession(configuration: configuration)
	}()

	required init(with app: App.Bundle, repository: UpdateRepository?, completionBlock: @escaping UpdateCheckerCompletionBlock) {
		self.app = app
		self.source = VendorUpdateSource(appURL: app.fileURL)

		super.init()

		self.completionBlock = {
			if let update = self.update {
				completionBlock(.success(update))
			} else {
				completionBlock(.failure(self.error ?? LatestError.updateInfoUnavailable))
			}
		}
	}


	// MARK: - Operation

	override func execute() {
		guard let source else {
			self.finish(with: LatestError.updateInfoUnavailable)
			return
		}

		switch source {
		case .vsCode(let product):
			self.checkVSCode(product)
		case .electron(let feed):
			self.checkElectron(feed)
		}
	}

	/// Queries the VS Code-compatible update API.
	private func checkVSCode(_ product: VSCodeProduct) {
		let urls = product.updateURLs(installedVersion: self.app.version.versionNumber ?? "", platform: Self.platform)
		guard !urls.isEmpty else {
			self.finish(with: LatestError.updateInfoUnavailable)
			return
		}

		let group = DispatchGroup()
		let lock = NSLock()
		var results = [VSCodeUpdate]()

		for url in urls {
			group.enter()
			self.session.dataTask(with: url) { data, response, error in
				defer { group.leave() }

				guard let response = response as? HTTPURLResponse,
					  (200..<300).contains(response.statusCode),
					  let data,
					  let result = Self.vsCodeUpdateInfo(from: data) else {
					return
				}

				lock.lock()
				results.append(result)
				lock.unlock()
			}.resume()
		}

		group.notify(queue: .global()) { [weak self] in
			guard let self else { return }

			lock.lock()
			let result = results.max(by: { $0.version < $1.version })
			lock.unlock()

			guard !self.isCancelled else {
				self.finish()
				return
			}

			guard let result else {
				self.finish(with: LatestError.updateInfoUnavailable)
				return
			}

			let releaseNotes = product.releaseNotesURL.map { App.Update.ReleaseNotes.url(url: $0) }
			self.update = self.makeUpdate(version: result.version, date: result.date, releaseNotes: releaseNotes)
			self.finish()
		}
	}

	/// Reads the electron-updater feed shipped with the app.
	private func checkElectron(_ feed: ElectronFeed) {
		self.session.dataTask(with: feed.feedURL) { [weak self] data, response, error in
			guard let self else { return }

			guard !self.isCancelled else {
				self.finish()
				return
			}

			guard let response = response as? HTTPURLResponse,
				  (200..<300).contains(response.statusCode),
				  let data,
				  let result = Self.electronUpdateInfo(from: data) else {
				self.finish(with: LatestError.updateInfoUnavailable)
				return
			}

			self.update = self.makeUpdate(version: result.version, date: result.date, releaseNotes: nil)
			self.finish()
		}.resume()
	}

	/// Builds the update representation. The app itself performs the update, so the action just
	/// opens it.
	private func makeUpdate(version: Version, date: Date?, releaseNotes: App.Update.ReleaseNotes?) -> App.Update {
		return App.Update(app: self.app, remoteVersion: version, minimumOSVersion: nil, source: .vendor, date: date, releaseNotes: releaseNotes, updateAction: .external(label: self.app.name, block: { app in
			app.open()
		}))
	}


	// MARK: - Feed Parsing

	/// A parsed response from a VS Code-compatible update endpoint.
	struct VSCodeUpdate {
		let version: Version
		let date: Date?
	}

	/// Parses a VS Code-compatible update response.
	///
	/// The endpoint returns the newest available version, even when the calling app is already up
	/// to date, so callers compare the result against the installed version.
	static func vsCodeUpdateInfo(from data: Data) -> VSCodeUpdate? {
		guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

		let versionStrings = [json["productVersion"], json["name"]].compactMap { $0 as? String }
		guard let versionString = versionStrings.first(where: { $0.first?.isNumber == true }),
			  let number = VersionParser.parse(versionNumber: versionString),
			  !number.isEmpty else {
			return nil
		}

		let timestamp = (json["timestamp"] as? NSNumber)?.doubleValue
		let date = timestamp.flatMap { value -> Date? in
			guard value > 0 else { return nil }
			// VS Code reports milliseconds.
			return Date(timeIntervalSince1970: value > 10_000_000_000 ? value / 1000 : value)
		}

		return VSCodeUpdate(version: Version(versionNumber: number, buildNumber: nil), date: date)
	}

	/// Parses an electron-updater `latest-mac.yml` feed.
	static func electronUpdateInfo(from data: Data) -> (version: Version, date: Date?)? {
		guard let contents = String(data: data, encoding: .utf8) else { return nil }

		var versionString: String?
		var date: Date?

		for line in contents.components(separatedBy: .newlines) {
			guard let (key, value) = topLevelValue(from: line) else { continue }

			switch key {
			case "version":
				versionString = value
			case "releaseDate":
				date = Self.date(from: value)
			default:
				break
			}
		}

		guard let versionString,
			  let number = VersionParser.parse(versionNumber: versionString),
			  !number.isEmpty else {
			return nil
		}

		return (Version(versionNumber: number, buildNumber: nil), date)
	}

	/// Returns the key and value of a top-level YAML entry.
	fileprivate static func topLevelValue(from line: String) -> (key: String, value: String)? {
		guard !line.hasPrefix(" "), !line.hasPrefix("\t"), !line.hasPrefix("#"),
			  let colon = line.firstIndex(of: ":") else {
			return nil
		}

		let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
		var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)

		if value.count >= 2,
		   (value.hasPrefix("'") && value.hasSuffix("'")) || (value.hasPrefix("\"") && value.hasSuffix("\"")) {
			value = String(value.dropFirst().dropLast())
		}

		guard !key.isEmpty, !value.isEmpty else { return nil }
		return (key, value)
	}

	/// Parses the ISO 8601 dates used by electron-builder feeds.
	private static func date(from string: String) -> Date? {
		let formatter = ISO8601DateFormatter()
		formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
		if let date = formatter.date(from: string) {
			return date
		}

		formatter.formatOptions = [.withInternetDateTime]
		return formatter.date(from: string)
	}

}


// MARK: - Feed Detection

/// An update feed found inside an app bundle.
enum VendorUpdateSource {

	/// A VS Code-compatible update endpoint.
	case vsCode(VSCodeProduct)

	/// An electron-updater feed.
	case electron(ElectronFeed)

	init?(appURL: URL) {
		let resources = appURL
			.appendingPathComponent("Contents")
			.appendingPathComponent("Resources")

		if let product = VSCodeProduct(url: resources.appendingPathComponent("app").appendingPathComponent("product.json")) {
			self = .vsCode(product)
			return
		}

		if let feed = ElectronFeed(url: resources.appendingPathComponent("app-update.yml")) {
			self = .electron(feed)
			return
		}

		return nil
	}

}

/// The subset of a VS Code `product.json` needed to query its update API.
struct VSCodeProduct {

	/// The base URL of the update service.
	let updateURL: URL

	/// The release channel, e.g. `stable`.
	let quality: String

	/// The installed version.
	let version: String

	/// The installed commit.
	let commit: String

	/// The product slug used in Cursor-style update paths.
	let slug: String

	/// The release notes address, if the product provides one.
	let releaseNotesURL: URL?

	init?(url: URL) {
		guard let data = try? Data(contentsOf: url),
			  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			  let updateURLString = json["updateUrl"] as? String,
			  let updateURL = URL(string: updateURLString),
			  let scheme = updateURL.scheme?.lowercased(),
			  scheme == "http" || scheme == "https",
			  let host = updateURL.host?.lowercased(),
			  host != "example.com",
			  let quality = json["quality"] as? String, !quality.isEmpty,
			  let version = json["version"] as? String, !version.isEmpty,
			  let commit = json["commit"] as? String, commit.count >= 7,
			  let name = (json["nameShort"] as? String) ?? (json["applicationName"] as? String),
			  !name.isEmpty else {
			return nil
		}

		self.updateURL = updateURL
		self.quality = quality
		self.version = version
		self.commit = commit
		self.slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
		self.releaseNotesURL = Self.validatedHTTPURL(json["releaseNotesUrl"] as? String)
	}

	static func validatedHTTPURL(_ string: String?) -> URL? {
		guard let url = string.flatMap(URL.init(string:)),
			  let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https" else {
			return nil
		}
		return url
	}

	/// Returns the update endpoints to query.
	///
	/// Cursor uses an extended path, while VS Code uses the standard endpoint. Only one of them is
	/// expected to answer, so both are queried and the response with the newest version wins.
	func updateURLs(installedVersion: String, platform: String) -> [URL] {
		var urls = [URL]()

		var extended = self.updateURL
		for component in ["api", "update", platform, self.slug, installedVersion, "0.0.0", self.quality] {
			extended.appendPathComponent(component)
		}
		urls.append(extended)

		var standard = self.updateURL
		for component in ["api", "update", platform, self.quality, self.commit] {
			standard.appendPathComponent(component)
		}
		urls.append(standard)

		return urls
	}

}

/// An electron-updater feed described by `app-update.yml`.
struct ElectronFeed {

	/// The resolved address of the YAML feed.
	let feedURL: URL

	init?(url: URL) {
		guard let data = try? Data(contentsOf: url),
			  let contents = String(data: data, encoding: .utf8) else {
			return nil
		}

		var values = [String: String]()
		for line in contents.components(separatedBy: .newlines) {
			if let (key, value) = VendorUpdateCheckerOperation.topLevelValue(from: line) {
				values[key] = value
			}
		}

		guard let provider = values["provider"]?.lowercased() else { return nil }
		let channel = values["channel"] ?? "latest"

		switch provider {
		case "generic":
			guard let base = values["url"],
				  let baseURL = URL(string: base),
				  let scheme = baseURL.scheme?.lowercased(),
				  scheme == "http" || scheme == "https",
				  baseURL.host != nil else {
				return nil
			}

			self.feedURL = baseURL.appendingPathComponent("\(channel)-mac.yml")

		case "github":
			guard let owner = values["owner"], let repo = values["repo"] else { return nil }

			let string = "https://github.com/\(owner)/\(repo)/releases/latest/download/\(channel)-mac.yml"
			guard let feedURL = URL(string: string) else { return nil }
			self.feedURL = feedURL

		default:
			return nil
		}
	}

}
