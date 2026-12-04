//
//  ManualSources.swift
//  Latest
//

import AppKit

private let ManualSourcesKey = "ManualSourcesKey"

extension Notification.Name {

	/// Posted after a manual source was set or removed. The object is the bundle identifier of the app.
	static let manualSourcesDidChange = Notification.Name("LatestManualSourcesDidChange")

}

/// A GitHub repository whose releases are compared with an installed app.
struct GitHubRepository: Hashable, Codable {

	let owner: String
	let name: String

	/// The repository written as `owner/name`.
	var slug: String {
		"\(owner)/\(name)"
	}

	/// The repository's page on GitHub.
	var pageURL: URL {
		URL(string: "https://github.com/\(owner)/\(name)")!
	}

	/// The API endpoint describing the latest stable release.
	var latestReleaseAPIURL: URL {
		URL(string: "https://api.github.com/repos/\(owner)/\(name)/releases/latest")!
	}

	/// Why an input could not be read as a repository.
	enum ParseError: LocalizedError, Equatable {
		/// Nothing was entered.
		case empty

		/// The address belongs to another site.
		case notGitHub

		/// The input is not a repository in a recognized form.
		case invalidFormat

		var errorDescription: String? {
			switch self {
			case .empty:
				return NSLocalizedString("ManualSourceErrorEmpty", value: "Enter a repository such as owner/repo.", comment: "Validation message in the Add GitHub Source sheet when the field is empty.")
			case .notGitHub:
				return NSLocalizedString("ManualSourceErrorNotGitHub", value: "Only github.com repositories are supported.", comment: "Validation message in the Add GitHub Source sheet when the address belongs to another site.")
			case .invalidFormat:
				return NSLocalizedString("ManualSourceErrorInvalid", value: "This is not a valid repository. Use owner/repo or a github.com address.", comment: "Validation message in the Add GitHub Source sheet when the input is not a repository.")
			}
		}
	}

	private static let hosts: Set<String> = ["github.com", "www.github.com"]
	private static let ownerPattern = "^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}$"
	private static let namePattern = "^[A-Za-z0-9._-]{1,100}$"

	/// Reads `owner/repo` or a github.com address that points at a repository.
	static func parse(_ input: String) -> Result<GitHubRepository, ParseError> {
		var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { return .failure(.empty) }

		var isBare = true

		// A scheme must be http or https.
		if let range = text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) {
			let scheme = text[range].dropLast(3).lowercased()
			guard scheme == "http" || scheme == "https" else { return .failure(.notGitHub) }
			text = String(text[range.upperBound...])
			isBare = false
		}

		// Query and fragment carry nothing of interest.
		if let end = text.firstIndex(where: { $0 == "?" || $0 == "#" }) {
			text = String(text[..<end])
		}

		var parts = text.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
		guard let first = parts.first else { return .failure(.invalidFormat) }

		if !isBare || first.contains(".") || first.contains("@") || first.contains(":") {
			// The first part is a host.
			if first.contains("@") { return .failure(isBare && !first.contains(".") ? .notGitHub : .invalidFormat) }
			if first.contains(":") {
				let host = first.split(separator: ":", maxSplits: 1).first.map { $0.lowercased() } ?? ""
				return .failure(!isBare && hosts.contains(host) ? .invalidFormat : .notGitHub)
			}
			guard hosts.contains(first.lowercased()) else { return .failure(.notGitHub) }
			parts.removeFirst()
		} else if parts.count != 2 {
			return .failure(.invalidFormat)
		}

		guard parts.count >= 2 else { return .failure(.invalidFormat) }

		let owner = parts[0]
		var name = parts[1]
		if name.lowercased().hasSuffix(".git") { name.removeLast(4) }

		guard owner.range(of: ownerPattern, options: .regularExpression) != nil,
			  name.range(of: namePattern, options: .regularExpression) != nil,
			  name != ".", name != ".." else {
			return .failure(.invalidFormat)
		}

		return .success(GitHubRepository(owner: owner, name: name))
	}
}


/// Stores the GitHub repository the user attached to an app, by bundle identifier.
enum ManualSources {

	/// The defaults the sources are stored in. Replaced in tests.
	nonisolated(unsafe) static var defaults: UserDefaults = .standard

	private static let lock = NSLock()

	/// The repository attached to the app. Stored values that are not a repository are ignored.
	static func repository(for bundleIdentifier: String) -> GitHubRepository? {
		lock.lock()
		defer { lock.unlock() }
		guard let value = stored()[bundleIdentifier], case .success(let repository) = GitHubRepository.parse(value) else { return nil }
		return repository
	}

	/// Attaches the repository to the app, or removes the source when `repository` is `nil`.
	static func set(_ repository: GitHubRepository?, for bundleIdentifier: String) {
		lock.lock()
		var values = stored()
		if let repository {
			guard values[bundleIdentifier] != repository.slug else {
				lock.unlock()
				return
			}
			values[bundleIdentifier] = repository.slug
		} else {
			guard values.removeValue(forKey: bundleIdentifier) != nil else {
				lock.unlock()
				return
			}
		}
		defaults.set(values, forKey: ManualSourcesKey)
		lock.unlock()
		NotificationCenter.default.post(name: .manualSourcesDidChange, object: bundleIdentifier)
	}

	/// Whether the user may attach a repository to an app with this source.
	///
	/// Sparkle is fully supported and the App Store updates its own apps. An app that already has a GitHub source has one.
	static func canAddSource(for source: App.Source) -> Bool {
		switch source {
		case .none, .vendor, .homebrew:
			return true
		case .sparkle, .appStore, .github:
			return false
		}
	}

	/// Must be called with the lock held.
	private static func stored() -> [String: String] {
		defaults.dictionary(forKey: ManualSourcesKey) as? [String: String] ?? [:]
	}
}
