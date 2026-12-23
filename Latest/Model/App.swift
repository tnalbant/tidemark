//
//  File.swift
//  Latest
//
//  Created by Max Langer on 05.01.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

import Cocoa

/// The combined representation of an app bundle and its associated update information.
class App {
	
	/// The bundle of the locally available app.
	let bundle: App.Bundle
	
	/// The result of an attempted update fetch operation.
	private let updateResult: Result<Update, Error>?
	
	/// Whether the app is ignored.
	let isIgnored: Bool
	
	
	// MARK: - Initialization
	
	/// Initializes the app with the given parameters.
	init(bundle: App.Bundle, update: Result<Update, Error>?, isIgnored: Bool) {
		self.bundle = bundle
		self.updateResult = Self.sanitize(update: update, for: bundle)
		self.isIgnored = isIgnored
	}
	
	/// Returns a new app object with an updated bundle.
	func with(bundle: Bundle) -> App {
		return App(bundle: bundle, update: self.updateResult, isIgnored: self.isIgnored)
	}
	
	/// Returns a new app object with an updated ignored state.
	func with(ignoredState: Bool) -> App {
		return App(bundle: self.bundle, update: self.updateResult, isIgnored: ignoredState)
	}
	
	
	// MARK: - Sanitization
	
	/// Sanitizes the update result for the given app bundle.
	///
	/// Used to clean up version information based on information provided by the app bundle.
	private static func sanitize(update: Result<Update, Error>?, for bundle: App.Bundle) -> Result<Update, Error>? {
		guard let update = try? update?.get() else {
			return update
		}
		
		return .success(update.sanitized(for: bundle))
	}
	
}

/// Convenience access to underlying properties.
extension App {
	
	private var update: Update? {
		switch updateResult {
		case .success(let update):
			return update
		default:
			return nil
		}
	}
	
	var error: Error? {
		switch updateResult {
		case .failure(let error):
			return error
		default:
			return nil
		}
	}
	
	/// Whether the last check of the app failed. Apps that simply have nothing to check do not count.
	var checkFailed: Bool {
		guard let error = self.error else { return false }
		return !UpdateCheckCoordinator.isExpectedNonResult(error)
	}

	
	// MARK: - Bundle Properties
	
	// The version currently present on the users computer
	var version: Version {
		return self.bundle.version
	}
	
	/// The display name of the app
	var name: String {
		return self.bundle.name
	}
	
	/// The bundle identifier of the app
	var identifier: Bundle.Identifier {
		return self.bundle.identifier
	}
	
	var bundleIdentifier: String {
		return self.bundle.bundleIdentifier
	}
	
	/// The url of the app on the users computer
	var fileURL: URL {
		return self.bundle.fileURL
	}

	/// The overall source the update is being fetched from.
	var source: Source {
		return update?.source ?? bundle.source
	}
	
	/// Whether the app can be updated within Latest.
	var supported: Bool {
		return self.source != .none
	}
	
	/// A key for caches that must survive the app object being replaced.
	///
	/// Every data store change creates a new `App` object for the same app, so keying a cache by object identity
	/// misses constantly. The installed version is part of the key, because updating an app replaces its icon.
	var iconCacheKey: String {
		return "\(self.identifier.absoluteString)|\(self.version.versionNumber ?? "")|\(self.version.buildNumber ?? "")"
	}

	/// A key for cached release notes: the app, its installed version and the version the notes belong to.
	var releaseNotesCacheKey: String {
		return "\(self.iconCacheKey)|\(self.remoteVersion?.versionNumber ?? "")|\(self.remoteVersion?.buildNumber ?? "")"
	}

	/// Whether the user chose to skip the currently available version.
	var isVersionSkipped: Bool {
		return SkippedVersions.isSkipped(self.remoteVersion, for: self.bundleIdentifier)
	}
	
	/// Until when the update of the app is snoozed, or `nil` if it is not snoozed.
	var snoozedUntil: Date? {
		return SnoozedUpdates.snoozedUntil(self.bundleIdentifier)
	}

	/// Whether the user snoozed the update of the app and the snooze has not ended yet.
	var isSnoozed: Bool {
		return SnoozedUpdates.isSnoozed(self.bundleIdentifier)
	}

	/// Whether the app has an update the user has not put aside: not ignored, not skipped and not snoozed.
	///
	/// Counts, badges, notifications and "Update All" are all based on this.
	var isPendingUpdate: Bool {
		return self.updateAvailable && !self.isIgnored && !self.isVersionSkipped && !self.isSnoozed
	}

	/// Whether the update of the app can be snoozed right now.
	var canSnooze: Bool {
		return self.isPendingUpdate
	}

	/// Whether the app should be visible in the app list with the given settings.
	///
	/// This is the single source of truth for the list filters, so counts shown in the
	/// toolbar, dock, and menu bar always match the rows the user can actually see.
	func isVisible(with settings: AppListSettings = .shared) -> Bool {
		// Filter installed updates
		if !settings.showInstalledUpdates && !((self.updateAvailable && !self.isVersionSkipped) || self.isIgnored || self.isProbablyOutdated) {
			return false
		}

		// Filter ignored apps
		if !settings.showIgnoredUpdates && self.isIgnored {
			return false
		}

		// Filter unsupported apps, unless there is something to say about them
		if !settings.includeUnsupportedApps && !self.supported && !self.isProbablyOutdated {
			return false
		}

		// Filter apps with limited update support, whether or not an update is currently available.
		if !settings.includeAppsWithLimitedSupport && self.source.supportState == .limited {
			return false
		}

		return true
	}

	/// The date Latest first saw the currently available version, if it was recorded.
	var firstSeenDate: Date? {
		return UpdateHistory.firstSeenDate(for: self.remoteVersion, bundleIdentifier: self.bundleIdentifier)
	}
	
	/// The date to display for this app: the release date if the source provides one,
	/// otherwise the date Latest first saw the available version.
	var displayDate: Date? {
		return self.latestUpdateDate ?? self.firstSeenDate
	}
	
	/// The date of the app when it was last updated.
	var updateDate: Date {
		return self.update?.date ?? self.bundle.modificationDate
	}

	
	// MARK: - Update Properties
	
	/// The newest version of the app available for download.
	var remoteVersion: Version? {
		return self.update?.remoteVersion
	}
	
	/// The release date of the update
	var latestUpdateDate : Date? {
		// Some feeds name a date that is yet to come. Nobody released anything then. A day covers every time zone.
		guard let date = self.update?.date, date < Date().addingTimeInterval(24 * 60 * 60) else { return nil }
		return date
	}
	
	/// The processor architectures the app supports.
	var architecture: ArchitectureSupport {
		return self.bundle.architecture
	}
	
	/// Whether the app only runs through Rosetta on Apple silicon.
	var isIntelOnly: Bool {
		return self.architecture == .intelOnly
	}
	
	/// Years since the newest known release, when it is long enough ago to suggest the app is abandoned.
	var mayBeAbandonedYears: Int? {
		return Self.abandonmentYears(latestRelease: self.latestUpdateDate)
	}
	
	/// The whole years between a release and now, or `nil` when that is under two years or the date is unknown.
	static func abandonmentYears(latestRelease: Date?, now: Date = Date()) -> Int? {
		guard let latestRelease else { return nil }
		let years = Calendar.current.dateComponents([.year], from: latestRelease, to: now).year ?? 0
		return years >= 2 ? years : nil
	}
	
	/// The release notes of the update
	var releaseNotes: Update.ReleaseNotes? {
		return self.update?.releaseNotes
	}
	
	/// Whether an update is available for the given app.
	var updateAvailable: Bool {
		return self.update?.updateAvailable ?? false
	}
	
	/// Whether the app is currently being updated.
	var isUpdating: Bool {
		return self.update?.isUpdating ?? false
	}
	
	/// Whether the update is performed using a built in updater.
	var usesBuiltInUpdater: Bool {
		return self.update?.usesBuiltInUpdater ?? false
	}
	
	/// The name of the external updater used to update this app.
	///
	/// Returns `nil` if `usesBuiltInUpdater` is `true`.
	var externalUpdaterName: String? {
		return self.update?.externalUpdaterName
	}
	
	/// Updates the app. This is a sub-classing hook. The default implementation opens the app.
	final func performUpdate(isBulkUpdate: Bool = false, options: UpdateOperation.Options = .init()) {
		self.update?.perform(isBulkUpdate: isBulkUpdate, options: options)
	}
	
	/// Cancels the ongoing app update.
	func cancelUpdate() {
		self.update?.cancelUpdate()
	}
	
	
	// MARK: - Actions
	
	/// Opens the app
	func open() {
		bundle.open()
	}
	
	/// Reveals the app at a given index in Finder
	func showInFinder() {
		NSWorkspace.shared.activateFileViewerSelecting([self.fileURL])
	}

	
	// MARK: - Display Utilities
	
	/// Returns an attributed string that highlights a given search query within this app's name.
	func highlightedName(for query: String?) -> NSAttributedString {
		let name = bundle.name
		let attributedName = NSMutableAttributedString(string: name)
		
		if let queryString = query, let selectedRange = name.range(of: queryString, options: .caseInsensitive) {
			attributedName.addAttribute(.foregroundColor, value: NSColor(resource: .fadedSearchText), range: NSMakeRange(0, name.count))
			attributedName.removeAttribute(.foregroundColor, range: NSRange(selectedRange, in: name))
		}
		
		return attributedName
	}

}

// MARK: -  Version String Handling

extension App {
	
	/// A container holding the current and new version information
	struct DisplayableVersionInformation {
		
		/// The localized version of the app present on the computer
		var current: String {
			return String(format:  NSLocalizedString("LocalVersionFormat", comment: "The current version of an localy installed app. The placeholder %@ will be filled with the version number."), "\(self.rawCurrent)")
		}
		
		/// The new available version of the app
		var new: String? {
			if let new = self.rawNew {
				return String(format: NSLocalizedString("RemoteVersionFormat", comment: "The most recent version available for an app. The placeholder %@ will be filled with the version number."), "\(new)")
			}
			
			return nil
		}

		/// The versions in a compact form, e.g. "1.2.2 → 1.2.3".
		///
		/// Used where the labels of the individual versions would take too much space.
		/// - parameter updateAvailable: Whether the remote version is an actual update. If not, the remote
		/// version is not shown, as it may be older than or identical to the installed one.
		func compact(updateAvailable: Bool) -> String {
			guard updateAvailable, let rawNew, rawCurrent != rawNew else { return rawCurrent }
			return String(format: NSLocalizedString("CompactVersionFormat", value: "%1$@ → %2$@", comment: "Text for the current and the new version number, e.g. '1.2.2 → 1.2.3'. Has two parameters, the first being the current version, the second being the next version."), rawCurrent, rawNew)
		}

		/// Returns version string by optionally combining the current and new version.
		func combined(includeNew: Bool) -> String {
			if let rawNew, includeNew, rawCurrent != rawNew {
				String(format: NSLocalizedString("CombinedVersionFormat", comment: "Text for the current version number with option to update to a newer one, e.g. 'Version: 1.2.2 -> 1.2.3'. Has two parameters, the first being the current version, the second being the next version."), rawCurrent, rawNew)
			} else {
				String(format: NSLocalizedString("SingleCombinedVersionFormat", comment: "Text for the given version number, e.g. 'Version: 1.2.3'"), rawCurrent)
			}
		}
		
		var rawCurrent: String
		var rawNew: String?
		
	}
	
	/// Returns localized version information.
	var localizedVersionInformation: DisplayableVersionInformation? {
		let newVersion = update?.remoteVersion
		let currentVersion = self.bundle.version
		var versionInformation: DisplayableVersionInformation?
		
		if let v = currentVersion.versionNumber, let nv = newVersion?.versionNumber {
			versionInformation = DisplayableVersionInformation(rawCurrent: v, rawNew: nv)
		
			// If the shortVersion string is identical, but the bundle version is different
			// Show the Bundle version in brackets like: "1.3 (21)"
			if update?.updateAvailable ?? false, v == nv, let v = currentVersion.buildNumber, let nv = newVersion?.buildNumber {
				versionInformation?.rawCurrent += " (\(v))"
				versionInformation?.rawNew! += " (\(nv))"
			}
		} else if let v = currentVersion.buildNumber, let nv = newVersion?.buildNumber {
			versionInformation = DisplayableVersionInformation(rawCurrent: v, rawNew: nv)
		} else if let v = currentVersion.versionNumber ?? currentVersion.buildNumber {
			versionInformation = DisplayableVersionInformation(rawCurrent: v, rawNew: nil)
		}
		
		return versionInformation
	}
	
}

extension App {

	/// Whether the detail pane has to be shown again when the shown app is replaced by `new`.
	///
	/// Apps are value-like snapshots: an update replaces the object for the same identifier, so
	/// the identifier alone is not enough to decide that what is displayed is still correct.
	static func needsDetailRefresh(from old: App?, to new: App) -> Bool {
		guard let old else { return true }
		return old.identifier != new.identifier
			|| old.version != new.version
			|| old.remoteVersion != new.remoteVersion
			|| old.updateAvailable != new.updateAvailable
			|| old.isIgnored != new.isIgnored
			|| old.snoozedUntil != new.snoozedUntil
			|| old.source != new.source
	}

}

extension App: Hashable {
	
	static func ==(lhs: App, rhs: App) -> Bool {
		return lhs.identifier == rhs.identifier && lhs.version == rhs.version
	}
	
	/// Exclude the number of apps from the function
	func hash(into hasher: inout Hasher) {
		hasher.combine(self.identifier)
	}

}

extension App: CustomDebugStringConvertible {
	var debugDescription: String {
		return "App:\n\t- Bundle: \(self.bundle)\n\t- Update: \(self.update?.debugDescription ?? "None"))"
		
	}
}
