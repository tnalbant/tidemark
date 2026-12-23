//
//  AppListSnapshot.swift
//  Latest
//
//  Created by Max Langer on 08.01.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

/// Describes the contents of the app list: the apps in groups, which can be narrowed down by a search text.
///
/// The updates come first, grouped by who installs them. The other groups follow, see `Section.Kind`.
struct AppListSnapshot {

	/// The query after which apps can be filtered
	let filterQuery: String?

	/// The apps from which the content is created
	let apps: [App]

	/// Initializes the snapshot with the given list of apps and filter query.
	init(withApps apps: [App], filterQuery: String?) {
		self.filterQuery = filterQuery
		self.apps = apps
		self.entries = Self.generateEntries(from: apps, filterQuery: filterQuery)
	}

	/// The user-facable, sorted and filtered list of apps and sections. Observers of the data store will be notified, when this list changes.
	let entries: [Entry]
	
	/// Sorts and filters all available apps based on the given filter criteria.
	private static func generateEntries(from apps: [App], filterQuery: String?) -> [Entry] {
		// Mutable copy
		var visibleApps = apps
		
		visibleApps = visibleApps.filter { app in
			// Apply filter query
			if let filterQuery = filterQuery, !app.name.localizedCaseInsensitiveContains(filterQuery) {
				return false
			}

			// Apply the shared list visibility rules
			return app.isVisible()
		}
		
		// Sort apps based on setting. Sort keys are computed once per app instead of inside the comparator, which
		// runs O(n log n) times and would repeat lookups like the first-seen date for every comparison.
		let sortByName = AppListSettings.shared.sortOrder == .name
		let keyed = visibleApps.map { (app: $0, name: $0.name.lowercased(), date: sortByName ? nil : $0.displayDate) }
		let sorted = keyed.sorted { (item1, item2) -> Bool in
			if !sortByName {
				// Apps without a known date sort after the known ones.
				switch (item1.date, item2.date) {
				case let (date1?, date2?):
					return date1 > date2
				case (_?, nil):
					return true
				case (nil, _?):
					return false
				case (nil, nil):
					break
				}
			}
			return item1.name < item2.name
		}
		
		let groups = Dictionary(grouping: sorted.map(\.app), by: Section.Kind.init(of:))
		return Section.Kind.allCases.flatMap { kind -> [Entry] in
			guard let apps = groups[kind] else { return [] }
			return [.section(Section(kind: kind, numberOfApps: apps.count))] + apps.map(Entry.app)
		}
	}
	

	// MARK: - Accessors
	
	/// Returns the app at the given index, if any.
	func app(at index: Int) -> App? {
		if case .app(let app) = self.entries[index] {
			return app
		}
		
		return nil
	}
	
	func index(of app: App) -> Int? {
		return self.entries.firstIndex(where: { $0.isSimilar(to: .app(app)) })
	}
	
	func contains(_ app: App) -> Bool {
		return self.apps.contains { $0.identifier == app.identifier }
	}
	
	/// Returns whether there is a section at the given index
	func isSectionHeader(at index: Int) -> Bool {
		if case .section(_) = self.entries[index] {
			return true
		}
		
		return false
	}
	
	
}

extension AppListSnapshot {
	
	/// Defines one entry in the filtered update.
	enum Entry: Equatable, Hashable {
		
		/// Represents one app in the list.
		case app(App)
		
		/// Represents one section header in the list.
		case section(Section)
		
		func isSimilar(to entry: Entry) -> Bool {
			switch self {
			case .app(let app):
				if case .app(let other) = entry {
					return app.identifier == other.identifier
				}
			case .section(let section):
				if case .section(let other) = entry {
					return section.kind == other.kind
				}
			}
			
			return false
		}
		
	}
	
	/// A section used for grouping multiple results.
	struct Section: Equatable, Hashable {

		/// The groups of the list, in their order.
		enum Kind: String, CaseIterable {
			/// Updates Tidemark installs itself.
			case install
			/// Updates the App Store installs.
			case appStore
			/// Updates the apps install themselves.
			case inApp
			/// Updates that have to be downloaded from a web page.
			case web
			/// Updates the user put off for a while.
			case snoozed
			/// Apps Tidemark cannot check, but whose version in the Homebrew catalog is newer.
			case outdated
			/// Apps whose check failed.
			case failed
			/// Apps without an update to offer. This is no claim that they are current: some were not checked yet, and some have a skipped version.
			case installed
			/// Apps nothing knows a newest version of.
			case unchecked
			/// Apps the user ignores.
			case ignored

			/// The group an app belongs to.
			init(of app: App) {
				if app.isIgnored {
					self = .ignored
				} else if app.isVersionSkipped {
					// A skipped version is no update, but the app must not disappear.
					self = .installed
				} else if app.updateAvailable {
					self = app.isSnoozed ? .snoozed : Self.update(of: app)
				} else if app.isProbablyOutdated {
					self = .outdated
				} else if app.checkFailed {
					self = .failed
				} else if app.isUnchecked {
					self = .unchecked
				} else {
					self = .installed
				}
			}

			private static func update(of app: App) -> Kind {
				if app.usesBuiltInUpdater { return .install }
				switch app.source {
				case .appStore: return .appStore
				case .github: return .web
				case .none, .sparkle, .homebrew, .vendor: return .inApp
				}
			}

			/// Whether the group holds updates that wait for the user.
			var isUpdates: Bool {
				switch self {
				case .install, .appStore, .inApp, .web: true
				case .snoozed, .outdated, .failed, .installed, .unchecked, .ignored: false
				}
			}

			/// Whether the group can be closed. Updates are always in sight.
			var isCollapsible: Bool { !self.isUpdates }

			var title: String {
				switch self {
				case .install: NSLocalizedString("InstallableSection", value: "Ready to Update", comment: "Title of the group of updates Tidemark installs itself.")
				case .appStore: NSLocalizedString("AppStoreUpdatesSection", value: "In the App Store", comment: "Title of the group of updates the App Store installs.")
				case .inApp: NSLocalizedString("InAppSection", value: "Update in the App Itself", comment: "Title of the group of updates that the apps install themselves once they are open.")
				case .web: NSLocalizedString("WebSection", value: "Download from the Web", comment: "Title of the group of updates that have to be downloaded from a web page.")
				case .snoozed: NSLocalizedString("SnoozedAppsSection", value: "Snoozed", comment: "Table Section Header for apps whose update is snoozed")
				case .outdated: NSLocalizedString("OutdatedAppsSection", value: "Probably Outdated", comment: "Table Section Header for apps Tidemark cannot check, but whose version in the Homebrew catalog is newer")
				case .failed: NSLocalizedString("FailedAppsSection", value: "Could Not Be Checked", comment: "Table Section Header for apps whose update check failed")
				case .installed: NSLocalizedString("InstalledAppsSection", comment: "Table Section Header for already installed apps")
				case .unchecked: NSLocalizedString("VersionNotChecked", value: "Not checked", comment: "Note in the version card for apps Latest cannot check, e.g. Mac App Store apps.")
				case .ignored: NSLocalizedString("IgnoredAppsSection", comment: "Table Section Header for ignored apps")
				}
			}
		}

		let kind: Kind

		/// The number of apps this section encloses.
		let numberOfApps: Int
	}
}
