//
//  AppListSnapshot.swift
//  Latest
//
//  Created by Max Langer on 08.01.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

/// Describes the contents of the app list.
///
/// This structure supports the following states:
/// - All apps with updates available, followed by those whose update is snoozed, those that are probably outdated
///   and those that could not be checked
/// - All installed apps, separated from the ones with updates through sections
/// - A filtered list of apps based on a given filter string
struct AppListSnapshot {
	
	/// The scope selected by the sidebar filter control.
	enum ListFilter: Int, CaseIterable {
		case all
		case updates
		case installed

		var title: String {
			switch self {
			case .all:
				return NSLocalizedString("ListFilterAll", value: "All", comment: "Sidebar filter showing all apps.")
			case .updates:
				return NSLocalizedString("ListFilterUpdates", value: "Updates", comment: "Sidebar filter showing apps with updates.")
			case .installed:
				return NSLocalizedString("ListFilterInstalled", value: "Installed", comment: "Sidebar filter showing installed apps without updates.")
			}
		}
	}

	/// The query after which apps can be filtered
	let filterQuery: String?
	
	/// The scope of apps included in the snapshot.
	let filter: ListFilter

	/// The apps from which the content is created
	let apps: [App]

	/// Initializes the snapshot with the given list of apps and filter query.
	init(withApps apps: [App], filterQuery: String?, filter: ListFilter = .all) {
		self.filterQuery = filterQuery
		self.filter = filter
		self.apps = apps
		self.entries = Self.generateEntries(from: apps, filterQuery: filterQuery, filter: filter)
	}

	/// Returns a new snapshot containing an updated filter query.
	func updated(with filterQuery: String?) -> AppListSnapshot {
		return AppListSnapshot(withApps: self.apps, filterQuery: filterQuery, filter: self.filter)
	}

	/// Returns a snapshot with a different sidebar scope.
	func updated(filter: ListFilter) -> AppListSnapshot {
		return AppListSnapshot(withApps: self.apps, filterQuery: self.filterQuery, filter: filter)
	}

	/// Returns an updated snapshot.
	func updated() -> AppListSnapshot {
		return AppListSnapshot(withApps: self.apps, filterQuery: self.filterQuery, filter: self.filter)
	}
	
	/// The user-facable, sorted and filtered list of apps and sections. Observers of the data store will be notified, when this list changes.
	let entries: [Entry]
	
	/// Sorts and filters all available apps based on the given filter criteria.
	private static func generateEntries(from apps: [App], filterQuery: String?, filter: ListFilter) -> [Entry] {
		// Mutable copy
		var visibleApps = apps
		
		visibleApps = visibleApps.filter { app in
			switch filter {
			case .all:
				break
			case .updates:
				guard ((app.updateAvailable && !app.isVersionSkipped) || app.isProbablyOutdated) && !app.isIgnored else { return false }
			case .installed:
				guard (!app.updateAvailable || app.isVersionSkipped) && !app.isIgnored else { return false }
			}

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
		
		// Build the final list in one pass over the sorted apps.
		var availableUpdates = [Entry]()
		var installedUpdates = [Entry]()
		var snoozedUpdates = [Entry]()
		var outdatedApps = [Entry]()
		var failedChecks = [Entry]()
		var ignoredUpdates = [Entry]()
		for app in sorted.map(\.app) {
			if app.isIgnored {
				ignoredUpdates.append(.app(app))
			} else if app.isVersionSkipped {
				// A skipped version is no update, but the app must not disappear.
				installedUpdates.append(.app(app))
			} else if app.updateAvailable && app.isSnoozed {
				snoozedUpdates.append(.app(app))
			} else if app.updateAvailable {
				availableUpdates.append(.app(app))
			} else if app.isProbablyOutdated {
				outdatedApps.append(.app(app))
			} else if app.checkFailed {
				failedChecks.append(.app(app))
			} else {
				installedUpdates.append(.app(app))
			}
		}
		
		if !availableUpdates.isEmpty {
			availableUpdates.insert(.section(Self.updatableAppsSection(withCount: availableUpdates.count)), at: 0)
		}
		if !snoozedUpdates.isEmpty {
			snoozedUpdates.insert(.section(Self.snoozedAppsSection(withCount: snoozedUpdates.count)), at: 0)
		}
		if !outdatedApps.isEmpty {
			outdatedApps.insert(.section(Self.outdatedAppsSection(withCount: outdatedApps.count)), at: 0)
		}
		if !failedChecks.isEmpty {
			failedChecks.insert(.section(Self.failedAppsSection(withCount: failedChecks.count)), at: 0)
		}
		if !installedUpdates.isEmpty {
			installedUpdates.insert(.section(Self.updatedAppsSection(withCount: installedUpdates.count)), at: 0)
		}
		if !ignoredUpdates.isEmpty {
			ignoredUpdates.insert(.section(Self.ignoredAppsSection(withCount: ignoredUpdates.count)), at: 0)
		}
		
		return availableUpdates + snoozedUpdates + outdatedApps + failedChecks + installedUpdates + ignoredUpdates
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
	
	
	// MARK: - Section Builder
	
	private static func updatableAppsSection(withCount numberOfApps: Int) -> Section {
		let title = NSLocalizedString("AvailableUpdatesSection", comment: "Table Section Header for available updates")
		let shortTitle = NSLocalizedString("AvailableSection", comment: "Touch Bar section title for available updates")
		return Section(title: title, shortTitle: shortTitle, numberOfApps: numberOfApps)
	}
	
	private static func updatedAppsSection(withCount numberOfApps: Int) -> Section {
		let title = NSLocalizedString("InstalledAppsSection", comment: "Table Section Header for already installed apps")
		let shortTitle = NSLocalizedString("InstalledSection", comment: "Touch Bar section title for installed apps")
		return Section(title: title, shortTitle: shortTitle, numberOfApps: numberOfApps)
	}

	private static func snoozedAppsSection(withCount numberOfApps: Int) -> Section {
		let title = NSLocalizedString("SnoozedAppsSection", value: "Snoozed", comment: "Table Section Header for apps whose update is snoozed")
		let shortTitle = NSLocalizedString("SnoozedSection", value: "Snoozed", comment: "Touch Bar section title for apps whose update is snoozed")
		return Section(title: title, shortTitle: shortTitle, numberOfApps: numberOfApps)
	}

	private static func outdatedAppsSection(withCount numberOfApps: Int) -> Section {
		let title = NSLocalizedString("OutdatedAppsSection", value: "Probably Outdated", comment: "Table Section Header for apps Tidemark cannot check, but whose version in the Homebrew catalog is newer")
		return Section(title: title, shortTitle: title, numberOfApps: numberOfApps)
	}

	private static func failedAppsSection(withCount numberOfApps: Int) -> Section {
		let title = NSLocalizedString("FailedAppsSection", value: "Could Not Be Checked", comment: "Table Section Header for apps whose update check failed")
		return Section(title: title, shortTitle: title, numberOfApps: numberOfApps)
	}

	private static func ignoredAppsSection(withCount numberOfApps: Int) -> Section {
		let title = NSLocalizedString("IgnoredAppsSection", comment: "Table Section Header for ignored apps")
		let shortTitle = NSLocalizedString("IgnoredSection", comment: "Touch Bar section title for ignored apps")
		return Section(title: title, shortTitle: shortTitle, numberOfApps: numberOfApps)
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
					return section.title == other.title
				}
			}
			
			return false
		}
		
	}
	
	/// A section used for grouping multiple results.
	struct Section: Equatable, Hashable {
		
		/// The title of the section.
		let title: String
		
		/// A shorter representation of the sections title.
		let shortTitle: String
		
		/// The number of apps this section encloses.
		let numberOfApps: Int
		
		
		// MARK: - Protocol Overrides
		
		/// Exclude the number of apps from the function
		static func ==(lhs: Section, rhs: Section) -> Bool {
			return lhs.title == rhs.title && lhs.numberOfApps == rhs.numberOfApps
		}
		
		/// Exclude the number of apps from the function
		func hash(into hasher: inout Hasher) {
			hasher.combine(title)
		}
		
	}
}
