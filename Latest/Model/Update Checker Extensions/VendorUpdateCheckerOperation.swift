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
		configuration.httpAdditionalHeaders = ["User-Agent": "Tidemark"]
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

		self.queryVSCodeEndpoints(urls[...], product: product)
	}

	/// Asks the endpoints one after another and uses the first usable answer.
	///
	/// The endpoints can serve different release channels. Taking the newest answer of several could
	/// report a version the app itself never offers, so the later endpoints are only a fallback.
	private func queryVSCodeEndpoints(_ urls: ArraySlice<URL>, product: VSCodeProduct) {
		guard let url = urls.first else {
			self.finish(with: LatestError.updateInfoUnavailable)
			return
		}

		self.session.dataTask(with: url) { [weak self] data, response, error in
			guard let self else { return }

			guard !self.isCancelled else {
				self.finish()
				return
			}

			let releaseNotes = product.releaseNotesURL.map { App.Update.ReleaseNotes.url(url: $0) }
			switch Self.vsCodeEndpointAnswer(data: data, response: response) {
			case .update(let result):
				self.update = self.makeUpdate(version: result.version, date: result.date, releaseNotes: releaseNotes)
				self.finish()
			case .upToDate:
				// The endpoint knows the installed build and has nothing newer, so the app is current.
				self.update = self.makeUpdate(version: self.app.version, date: nil, releaseNotes: releaseNotes)
				self.finish()
			case .unusable:
				self.queryVSCodeEndpoints(urls.dropFirst(), product: product)
			}
		}.resume()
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
	/// What a VS Code-compatible update endpoint answered.
	enum VSCodeEndpointAnswer {
		/// The endpoint offers this version.
		case update(VSCodeUpdate)
		/// The endpoint answered "204 No Content": there is nothing newer than the installed build.
		case upToDate
		/// The endpoint does not exist for this product or failed. The next endpoint is asked.
		case unusable
	}

	static func vsCodeEndpointAnswer(data: Data?, response: URLResponse?) -> VSCodeEndpointAnswer {
		guard let response = response as? HTTPURLResponse else { return .unusable }
		if response.statusCode == 204 { return .upToDate }
		guard (200..<300).contains(response.statusCode), let data, let result = vsCodeUpdateInfo(from: data) else {
			return .unusable
		}
		return .update(result)
	}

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
			  let updateURL = Self.validatedHTTPSURL(json["updateUrl"] as? String),
			  let host = updateURL.host?.lowercased(),
			  host != "example.com",
			  let quality = json["quality"] as? String, Self.isSafePathComponent(quality),
			  let version = json["version"] as? String, !version.isEmpty,
			  let commit = json["commit"] as? String, commit.count >= 7, Self.isSafePathComponent(commit),
			  let name = (json["nameShort"] as? String) ?? (json["applicationName"] as? String),
			  !name.isEmpty else {
			return nil
		}

		self.updateURL = updateURL
		self.quality = quality
		self.version = version
		self.commit = commit
		self.slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
		self.releaseNotesURL = Self.validatedHTTPSURL(json["releaseNotesUrl"] as? String)
	}

	/// Returns the address only if it is a secure web address.
	///
	/// Plain HTTP would let anyone on the network fake a version or release notes.
	/// The address must also name a public host: any app on the Mac can write this file, and it
	/// should not be able to make Tidemark send requests to this Mac or the local network.
	static func validatedHTTPSURL(_ string: String?) -> URL? {
		guard let url = string.flatMap(URL.init(string:)),
			  url.scheme?.lowercased() == "https",
			  let host = url.host, isPublicHostName(host) else {
			return nil
		}
		return url
	}

	/// Whether the host is a public name, not `localhost`, a `.local` name or an IP address.
	///
	/// Real update services are reached by name, so IP addresses are rejected outright.
	static func isPublicHostName(_ host: String) -> Bool {
		let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
		guard !host.isEmpty, host.contains("."), !host.contains(":") else { return false }
		for suffix in ["localhost", ".local", ".internal", ".lan", ".home.arpa"] where host == suffix || host.hasSuffix(suffix) {
			return false
		}
		let isIPv4 = host.split(separator: ".").allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
		return !isIPv4
	}

	/// Whether a value from an app bundle is safe to use as one segment of an update address.
	///
	/// Rejects anything that could change the path or query, such as `/`, `..`, `?` or `#`.
	static func isSafePathComponent(_ value: String) -> Bool {
		guard !value.isEmpty, value.count <= 100, value != ".", value != ".." else { return false }
		let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
		return value.unicodeScalars.allSatisfy(allowed.contains)
	}

	/// Returns the update endpoints to query, primary endpoint first.
	///
	/// Cursor uses an extended path below a service path (`/updates`), while VS Code uses the
	/// standard endpoint on a bare host. The service path tells which one is primary; the other one
	/// is only a fallback for when the primary fails.
	func updateURLs(installedVersion: String, platform: String) -> [URL] {
		var extended = self.updateURL
		for component in ["api", "update", platform, self.slug, installedVersion, "0.0.0", self.quality] {
			extended.appendPathComponent(component)
		}

		var standard = self.updateURL
		for component in ["api", "update", platform, self.quality, self.commit] {
			standard.appendPathComponent(component)
		}

		let hasServicePath = self.updateURL.pathComponents.contains { $0 != "/" }
		return hasServicePath ? [extended, standard] : [standard, extended]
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
		guard VSCodeProduct.isSafePathComponent(channel) else { return nil }

		switch provider {
		case "generic":
			guard let baseURL = VSCodeProduct.validatedHTTPSURL(values["url"]) else {
				return nil
			}

			self.feedURL = baseURL.appendingPathComponent("\(channel)-mac.yml")

		case "github":
			guard let owner = values["owner"], let repo = values["repo"],
				  VSCodeProduct.isSafePathComponent(owner), VSCodeProduct.isSafePathComponent(repo) else { return nil }

			let string = "https://github.com/\(owner)/\(repo)/releases/latest/download/\(channel)-mac.yml"
			guard let feedURL = URL(string: string) else { return nil }
			self.feedURL = feedURL

		default:
			return nil
		}
	}

}
