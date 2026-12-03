//
//  AppStoreUpdateCheckerOperation.swift
//  Latest
//
//  Created by Max Langer on 03.10.19.
//  Copyright © 2019 Max Langer. All rights reserved.
//

import Cocoa

/// Checks Mac App Store apps for updates through Apple's public lookup service.
///
/// Only the check is done here. Updating opens the app's App Store page, where the user installs the update:
/// installing from within this app needs Apple's private App Store frameworks and a privileged helper.
class AppStoreUpdateCheckerOperation: StatefulOperation, UpdateCheckerOperation, @unchecked Sendable {

	// MARK: - Update Check

	static var sourceType: App.Source {
		return .appStore
	}

	static func canPerformUpdateCheck(forAppAt url: URL) -> Bool {
		guard let receiptURL = Bundle(url: url)?.appStoreReceiptURL else { return false }

		// Mac apps carry a receipt. iOS apps are wrapped in a macOS bundle and only come from the App Store.
		return FileManager.default.fileExists(atPath: receiptURL.path) || receiptURL.path.contains("WrappedBundle")
	}

	required init(with app: App.Bundle, repository: UpdateRepository?, completionBlock: @escaping UpdateCheckerCompletionBlock) {
		self.app = app

		super.init()

		self.completionBlock = {
			guard !self.isCancelled else { return }

			if let update = self.update {
				completionBlock(.success(update))
			} else {
				completionBlock(.failure(self.error ?? LatestError.updateInfoUnavailable))
			}
		}
	}

	/// The bundle to be checked for updates.
	private let app: App.Bundle

	/// The update fetched during this operation.
	private var update: App.Update?

	private let session: URLSession = {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 15
		configuration.timeoutIntervalForResource = 30
		configuration.httpAdditionalHeaders = ["User-Agent": "Tidemark"]
		return URLSession(configuration: configuration)
	}()


	// MARK: - Operation

	override func execute() {
		// macOS installers carry a receipt but are not updated through the store.
		if self.app.bundleIdentifier.contains("com.apple.InstallAssistant") {
			self.finish(with: LatestError.updateInfoUnavailable)
			return
		}

		// `desktopSoftware` is the more accurate entity for native Mac apps; `macSoftware` also covers
		// Catalyst and iOS apps, but may return iPad metadata. Prefer the former and fall back to the latter.
		self.fetchEntry(entity: "desktopSoftware") { result in
			switch result {
			case .success(let entry):
				self.finish(with: entry)
			case .failure:
				self.fetchEntry(entity: "macSoftware") { result in
					switch result {
					case .success(let entry):
						self.finish(with: entry)
					case .failure(let error):
						self.finish(with: error)
					}
				}
			}
		}
	}

	private func finish(with entry: AppStoreEntry) {
		let pageURL = entry.pageURL
		let action = App.Update.Action.external(label: NSLocalizedString("AppStoreSource", comment: "The source name of apps loaded from the App Store."), block: { _ in
			NSWorkspace.shared.open(pageURL)
		})

		self.update = App.Update(app: self.app, remoteVersion: Version(versionNumber: entry.versionNumber, buildNumber: nil), minimumOSVersion: entry.minimumOSVersion, source: .appStore, date: entry.date, releaseNotes: entry.releaseNotes, updateAction: action)
		self.finish()
	}

	/// Looks the app up in the store of the user's region.
	private func fetchEntry(entity: String, completion: @escaping (Result<AppStoreEntry, Error>) -> Void) {
		guard let url = Self.lookupURL(bundleIdentifier: self.app.bundleIdentifier, entity: entity, region: Locale.current.region?.identifier) else {
			completion(.failure(LatestError.updateInfoUnavailable))
			return
		}

		let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
		self.session.dataTask(with: request) { data, response, error in
			guard error == nil, let data, (response as? HTTPURLResponse)?.statusCode == 200 else {
				completion(.failure(error ?? LatestError.updateInfoUnavailable))
				return
			}

			do {
				guard let entry = try JSONDecoder().decode(AppStoreLookup.self, from: data).results.first else {
					completion(.failure(LatestError.updateInfoUnavailable))
					return
				}
				completion(.success(entry))
			} catch {
				completion(.failure(error))
			}
		}.resume()
	}

	/// The lookup address for the given app, store kind and region.
	static func lookupURL(bundleIdentifier: String, entity: String, region: String?) -> URL? {
		var components = URLComponents(string: "https://itunes.apple.com/lookup")
		components?.queryItems = [
			URLQueryItem(name: "limit", value: "1"),
			URLQueryItem(name: "entity", value: entity),
			URLQueryItem(name: "country", value: region ?? "US"),
			URLQueryItem(name: "bundleId", value: bundleIdentifier)
		]
		return components?.url
	}

}


// MARK: - Decoding

/// The answer of the App Store lookup service.
struct AppStoreLookup: Decodable {

	/// The entries found for the requested app.
	let results: [AppStoreEntry]

}

/// A single app found by the App Store lookup service.
struct AppStoreEntry: Decodable {

	/// The version number currently in the store.
	let versionNumber: String

	/// The release notes as plain text.
	let releaseNotesText: String?

	/// The release date of the current version.
	let date: Date?

	/// The app's page, opened in the App Store app.
	let pageURL: URL

	/// The minimum OS version required to run this version.
	let minimumOSVersion: OperatingSystemVersion?

	enum CodingKeys: String, CodingKey {
		case versionNumber = "version"
		case releaseNotes
		case date = "currentVersionReleaseDate"
		case pageURL = "trackViewUrl"
		case minimumOSVersion = "minimumOsVersion"
	}

	init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)

		self.versionNumber = try container.decode(String.self, forKey: .versionNumber)
		self.releaseNotesText = try container.decodeIfPresent(String.self, forKey: .releaseNotes)

		if let date = try container.decodeIfPresent(String.self, forKey: .date) {
			self.date = ISO8601DateFormatter().date(from: date)
		} else {
			self.date = nil
		}

		guard let pageURL = Self.storePageURL(from: try container.decode(String.self, forKey: .pageURL)) else {
			throw LatestError.updateInfoUnavailable
		}
		self.pageURL = pageURL

		if let osVersion = try container.decodeIfPresent(String.self, forKey: .minimumOSVersion) {
			self.minimumOSVersion = try? OperatingSystemVersion(string: osVersion)
		} else {
			self.minimumOSVersion = nil
		}
	}

	/// Turns the store's web page into an address the App Store app opens. Only Apple's own pages are accepted.
	static func storePageURL(from string: String) -> URL? {
		guard var components = URLComponents(string: string), components.scheme == "https", let host = components.host?.lowercased(), host == "apps.apple.com" || host == "itunes.apple.com" else {
			return nil
		}
		components.scheme = "macappstore"
		return components.url
	}

	/// The release notes, with the store's plain text escaped so it cannot add markup.
	var releaseNotes: App.Update.ReleaseNotes? {
		guard let text = releaseNotesText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }

		let escaped = text
			.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
			.replacingOccurrences(of: "\"", with: "&quot;")
			.replacingOccurrences(of: "\n", with: "<br>")
		return .html(string: escaped)
	}

}
