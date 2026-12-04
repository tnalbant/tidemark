//
//  HomebrewCheckerOperation.swift
//  Latest
//
//  Created by Max Langer on 12.03.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

import Cocoa
import os

/// The operation for checking for updates via Homebrew.
class HomebrewCheckerOperation: StatefulOperation, UpdateCheckerOperation, @unchecked Sendable {
	
	static var sourceType: App.Source {
		return .none
	}
	
	/// The bundle to be checked for updates.
	private let bundle: App.Bundle
	
	/// The update fetched during the checking operation.
	fileprivate var update: App.Update?
	
	private let repository: UpdateRepository?
	
	static func canPerformUpdateCheck(forAppAt url: URL) -> Bool {
		return true
	}
		
	required init(with bundle: App.Bundle, repository: UpdateRepository?, completionBlock: @escaping UpdateCheckerCompletionBlock) {
		self.bundle =  bundle
		self.repository = repository
		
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

	/// Returns the casks Homebrew manages. Replaced in tests.
	nonisolated(unsafe) static var installedCaskTokens: () -> Set<String> = { HomebrewUpdateOperation.installedCaskTokens() }

	override func execute() {
		let installedTokens = Self.installedCaskTokens()

		// Without any Homebrew casks no app can be updated through Homebrew, whatever the repository says.
		guard !installedTokens.isEmpty else {
			self.finish(with: LatestError.notManagedByHomebrew)
			return
		}

		guard let repository else {
			self.finish(with: Self.repositoryUnavailableError(for: bundle, installedTokens: installedTokens))
			return
		}

		repository.updateInfo(for: bundle) { bundle, version, minimumOSVersion, homepage, downloadURL, token in
			guard let version, let token else {
				self.finish(with: repository.isAvailable ? LatestError.notManagedByHomebrew : Self.repositoryUnavailableError(for: bundle, installedTokens: installedTokens))
				return
			}

			// A cask with the same name may exist for an app that was installed manually. Its version
			// can belong to a different release channel (for example, a newer build that the app's own
			// updater does not offer yet), so it must not be reported as an update. Only casks that
			// Homebrew actually manages are a valid update source.
			guard HomebrewUpdateOperation.isInstalled(caskToken: token) else {
				Logger.update.notice("Ignoring update for \(bundle.name, privacy: .public): cask \(token, privacy: .public) is not installed through Homebrew")
				self.finish(with: LatestError.notManagedByHomebrew)
				return
			}
			
			// Some casks use a completely different version scheme than the app itself, most often a
			// release year. Comparing those always reports an update that can never be installed.
			if Self.versionSchemesAreIncompatible(installed: bundle.version, remote: version) {
				Logger.update.notice("Ignoring update for \(bundle.name, privacy: .public): incompatible version schemes \(bundle.version.versionNumber ?? "-", privacy: .public) and \(version.versionNumber ?? "-", privacy: .public)")
				self.finish(with: LatestError.versionSchemeMismatch)
				return
			}
			
			let releaseNotes = Self.releaseNotes(for: homepage) ?? Self.releaseNotes(for: downloadURL)

			// Update through Homebrew if it is available. Otherwise just open the app.
			let action: App.Update.Action
			if HomebrewUpdateOperation.canUpdate(caskToken: token) {
				action = .builtIn(block: { app, options in
					UpdateQueue.shared.addOperation(HomebrewUpdateOperation(bundleIdentifier: app.bundleIdentifier, appIdentifier: app.identifier, caskToken: token, options: options))
				})
			} else {
				action = .external(label: bundle.name, block: { app in
					app.open()
				})
			}

			self.update = App.Update(app: bundle, remoteVersion: version, minimumOSVersion: minimumOSVersion, source: .homebrew, date: nil, releaseNotes: releaseNotes, updateAction: action)
			self.finish()
		}
	}
	
	/// The result for an app when the cask list could not be loaded.
	///
	/// A single network failure must not mark every app as failed. Only apps that look like one of
	/// the installed casks could have had an update, so only those count as a failed check.
	static func repositoryUnavailableError(for bundle: App.Bundle, installedTokens: Set<String>) -> LatestError {
		mayBeManagedByHomebrew(appName: bundle.fileURL.lastPathComponent, installedTokens: installedTokens) ? .updateInfoUnavailable : .notManagedByHomebrew
	}

	/// Whether the app name resembles one of the installed cask tokens, e.g. `Visual Studio Code.app` and `visual-studio-code`.
	static func mayBeManagedByHomebrew(appName: String, installedTokens: Set<String>) -> Bool {
		let normalize = { (name: String) -> String in
			var name = name.lowercased()
			if name.hasSuffix(".app") { name.removeLast(4) }
			return String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
		}

		let app = normalize(appName)
		guard !app.isEmpty else { return false }

		return installedTokens.contains { token in
			let token = normalize(token)
			guard !token.isEmpty else { return false }
			if token == app { return true }
			guard min(token.count, app.count) >= 4 else { return false }
			return token.contains(app) || app.contains(token)
		}
	}

	/// Returns a page listing the releases of the project, if the given address belongs to one.
	///
	/// Both the project page and the download address are checked, because many casks keep their
	/// releases on GitHub while the project page is hosted elsewhere.
	private static func releaseNotes(for url: URL?) -> App.Update.ReleaseNotes? {
		guard let repository = Self.githubRepository(for: url) else { return nil }
		
		return .url(url: repository.appendingPathComponent("releases.atom"))
	}
	
	/// Returns the GitHub project address contained in the given URL, if there is one.
	private static func githubRepository(for url: URL?) -> URL? {
		guard let url, url.host == "github.com" else { return nil }
		
		let components = url.pathComponents.filter({ $0 != "/" })
		guard components.count >= 2 else { return nil }
		
		return URL(string: "https://github.com/\(components[0])/\(components[1])")
	}
	
	/// Whether two version numbers use different schemes, e.g. a release year instead of a version.
	static func versionSchemesAreIncompatible(installed: Version, remote: Version) -> Bool {
		guard let installedNumber = Self.leadingNumber(of: installed),
			  let remoteNumber = Self.leadingNumber(of: remote) else {
			return false
		}
		
		let isYear = { (value: Int) in (2000...2100).contains(value) }
		return isYear(remoteNumber) != isYear(installedNumber)
	}
	
	/// Returns the first number of a version string, e.g. `8` for `8.5.9307`.
	private static func leadingNumber(of version: Version) -> Int? {
		guard let string = version.versionNumber, let first = string.split(separator: ".").first else { return nil }
		return Int(first)
	}
	
}
