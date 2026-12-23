//
//  CatalogHint.swift
//  Latest
//

import Foundation

/// What the Homebrew catalog knows about an app that nobody checks: neither Homebrew, nor its own updater, nor a store.
///
/// This is information, not an update. The app may follow another channel or bring its own updater, so Tidemark never
/// installs anything because of it, and it does not count as an update.
struct CatalogHint: Equatable {

	/// The token of the cask.
	let token: String

	/// The version of the cask, as the catalog lists it.
	let version: Version

	/// The system version the new version needs, if the catalog says so.
	let minimumOSVersion: OperatingSystemVersion?

	/// The website of the app.
	let homepage: URL?

	init(token: String, version: Version, minimumOSVersion: OperatingSystemVersion? = nil, homepage: URL? = nil) {
		self.token = token
		self.version = version
		self.minimumOSVersion = minimumOSVersion
		// Only websites are ever opened.
		self.homepage = homepage.flatMap { ["https", "http"].contains($0.scheme?.lowercased()) ? $0 : nil }
	}

	/// How the installed version relates to the catalog.
	enum Comparison: Equatable {
		/// The catalog has a newer version this Mac can run. The value is that version, as shown to the user.
		case outdated(String)
		/// The catalog has no newer version.
		case current
		/// The version numbers cannot be compared.
		case unknown
	}

	/// Compares the installed version with the catalog.
	func comparison(with installed: Version, isSystemAtLeast: (OperatingSystemVersion) -> Bool = ProcessInfo.processInfo.isOperatingSystemAtLeast) -> Comparison {
		guard self.version.hasNumber, installed.hasNumber, !Version.schemesAreIncompatible(installed: installed, remote: self.version) else { return .unknown }
		let remote = self.version.resolvingCaskVersion(for: installed).sanitize(with: installed)
		guard installed < remote else { return .current }
		// A version for a newer macOS is no reason to act, and says nothing about the versions before it.
		if let minimumOSVersion, !isSystemAtLeast(minimumOSVersion) { return .unknown }
		return .outdated(self.version.versionNumber ?? self.version.buildNumber ?? "")
	}

	static func == (lhs: CatalogHint, rhs: CatalogHint) -> Bool {
		lhs.token == rhs.token && lhs.homepage == rhs.homepage
			&& lhs.version.versionNumber == rhs.version.versionNumber && lhs.version.buildNumber == rhs.version.buildNumber
	}
}

extension App {

	/// What the Homebrew catalog says about the app, if nothing else checks it.
	var catalogHint: CatalogHint? {
		if case .onlyInCatalog(let hint)? = self.error as? LatestError { return hint }
		return nil
	}

	/// The version of the Homebrew catalog, if it is newer than the installed one.
	var catalogVersion: String? {
		if case .outdated(let version)? = self.catalogHint?.comparison(with: self.version) { return version }
		return nil
	}

	/// Whether the app is probably outdated, although Tidemark cannot check it itself.
	var isProbablyOutdated: Bool {
		return self.catalogVersion != nil
	}

	/// Whether the last check found nothing that knows the newest version of the app.
	var isUnchecked: Bool {
		switch self.error as? LatestError {
		case .notManagedByHomebrew, .versionSchemeMismatch:
			return true
		case .onlyInCatalog(let hint):
			return hint.comparison(with: self.version) == .unknown
		default:
			return false
		}
	}
}
