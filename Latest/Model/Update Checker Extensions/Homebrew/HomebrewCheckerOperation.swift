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

	override func execute() {
		guard let repository else {
			self.finish()
			return
		}
		
		repository.updateInfo(for: bundle) { bundle, version, minimumOSVersion, homepage in
			defer { self.finish() }
			guard let version else { return }
			
			// Some casks use a completely different version scheme than the app itself, most often a
			// release year. Comparing those always reports an update that can never be installed.
			if Self.versionSchemesAreIncompatible(installed: bundle.version, remote: version) {
				Logger.update.notice("Ignoring update for \(bundle.name, privacy: .public): incompatible version schemes \(bundle.version.versionNumber ?? "-", privacy: .public) and \(version.versionNumber ?? "-", privacy: .public)")
				return
			}
			
			self.update = App.Update(app: bundle, remoteVersion: version, minimumOSVersion: minimumOSVersion, source: .homebrew, date: nil, releaseNotes: Self.releaseNotes(for: homepage), updateAction: .external(label: bundle.name, block: { app in
				app.open()
			}))
		}
	}
	
	/// Returns a page listing the releases of the project, if one can be derived from the given page.
	private static func releaseNotes(for homepage: URL?) -> App.Update.ReleaseNotes? {
		guard let homepage, homepage.host == "github.com" else { return nil }
		
		return .url(url: homepage.appendingPathComponent("releases"))
	}
	
	/// Whether two version numbers use different schemes, e.g. a release year instead of a version.
	private static func versionSchemesAreIncompatible(installed: Version, remote: Version) -> Bool {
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
