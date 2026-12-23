//
//  AppListSettings.swift
//  Latest
//
//  Created by Max Langer on 09.01.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

private let SortOptionsKey = "SortOptionsKey"
private let ShowInstalledUpdatesKey = "ShowInstalledUpdatesKey"
private let ShowIgnoredUpdatesKey = "ShowIgnoredUpdatesKey"

private let IncludeUnsupportedAppsKey = "ShowUnsupportedUpdatesKey"
private let IncludeAppsWithLimitedSupportKey = "IncludeAppsWithLimitedSupportKey"

private let ExpandedSectionsKey = "ExpandedSectionsKey"

private let SkippedVersionsKey = "SkippedVersionsKey"
private let UpdateHistoryKey = "UpdateHistoryKey"

/// Keeps the parsed form of one UserDefaults dictionary in memory.
///
/// Decoding the stored dictionaries on every call was expensive: the app list asks for the skipped version and
/// the first-seen date of every app on every refresh and inside sort comparators. `UserDefaults` hands out the same
/// object as long as the value is unchanged, so one identity check tells whether the parsed copy is still valid.
/// Changes made elsewhere (another process, a reset of the defaults) change that object and are picked up on the
/// next read. Callers must serialize access, the cache itself is not thread safe.
private struct StoredDictionaryCache<Value> {

	let key: String

	/// The stored object the parsed copy was made from.
	private var raw: AnyObject?

	/// The parsed copy, or `nil` if there is none yet or the stored value is unreadable.
	private var parsed: [String: Value]?

	init(key: String) {
		self.key = key
	}

	/// The stored dictionary, empty if there is none, or `nil` if the stored value has an unexpected type.
	mutating func read() -> [String: Value]? {
		let current = UserDefaults.standard.object(forKey: key) as AnyObject?
		if let parsed, Self.isSame(current, raw) { return parsed }

		guard let current else {
			raw = nil
			parsed = [:]
			return [:]
		}

		guard let values = current as? [String: Value] else {
			// Unreadable data is never cached, so a repaired value is noticed immediately.
			raw = nil
			parsed = nil
			return nil
		}

		raw = current
		parsed = values
		return values
	}

	/// Writes the dictionary to the defaults and keeps it in memory.
	mutating func write(_ values: [String: Value]) {
		UserDefaults.standard.set(values, forKey: key)
		raw = UserDefaults.standard.object(forKey: key) as AnyObject?
		parsed = values
	}

	private static func isSame(_ lhs: AnyObject?, _ rhs: AnyObject?) -> Bool {
		if lhs === rhs { return true }
		guard let lhs, let rhs else { return false }
		return lhs.isEqual(rhs)
	}

}

/// Remembers when Latest first saw a version being available.
///
/// Sources like Homebrew do not publish a release date, so this gives those rows a meaningful date
/// instead of the bundle's modification date.
enum UpdateHistory {
	
	private static let lock = NSLock()

	/// The parsed history. Guarded by `lock`.
	nonisolated(unsafe) private static var cache = StoredDictionaryCache<[String: Double]>(key: UpdateHistoryKey)

	/// The date the given version was first seen, if it was recorded.
	static func firstSeenDate(for version: Version?, bundleIdentifier: String) -> Date? {
		lock.lock()
		defer { lock.unlock() }
		guard let version, let value = self.stored()?[bundleIdentifier]?[self.key(for: version)] else { return nil }
		return Date(timeIntervalSinceReferenceDate: value)
	}
	
	/// Records the given version as seen now, if it has not been recorded before.
	static func record(_ version: Version?, for bundleIdentifier: String) {
		guard let version else { return }

		lock.lock()
		defer { lock.unlock() }

		// Unreadable stored data is left alone instead of being replaced by a nearly empty history.
		guard var values = self.stored() else { return }
		var versions = values[bundleIdentifier] ?? [:]
		let versionKey = self.key(for: version)
		
		guard versions[versionKey] == nil else { return }
		versions[versionKey] = Date.timeIntervalSinceReferenceDate
		
		// Keep the file small, only the most recent versions are of interest.
		if versions.count > 8 {
			let recent = versions.sorted { $0.value > $1.value }.prefix(8).map { ($0.key, $0.value) }
			versions = Dictionary(uniqueKeysWithValues: recent)
		}
		
		values[bundleIdentifier] = versions
		cache.write(values)
	}
	
	/// The stored history, empty if there is none, or `nil` if the stored value has an unexpected type.
	///
	/// Must be called with the lock held.
	private static func stored() -> [String: [String: Double]]? {
		return cache.read()
	}
	
	private static func key(for version: Version) -> String {
		return "\(version.versionNumber ?? "")|\(version.buildNumber ?? "")"
	}
	
}

/// Stores the update versions the user chose to skip.
///
/// The stored value is compared against the currently known remote version, so a newer release
/// shows up again without any further user interaction.
enum SkippedVersions {
	
	/// Posted after a version was skipped or a skip was undone.
	static let didChange = Notification.Name("LatestSkippedVersionsDidChange")
	
	/// The skipped version per bundle identifier, as shown to the user.
	static func all() -> [String: String] {
		lock.lock()
		defer { lock.unlock() }
		return (self.stored() ?? [:]).mapValues { key in
			let parts = key.split(separator: "|", omittingEmptySubsequences: false)
			return String(parts.first { !$0.isEmpty } ?? "")
		}
	}
	
	/// Serializes read-modify-write cycles, as skips can come from several threads.
	private static let lock = NSLock()

	/// The parsed skip markers. Guarded by `lock`.
	nonisolated(unsafe) private static var cache = StoredDictionaryCache<String>(key: SkippedVersionsKey)

	/// Whether the given version is skipped for the given bundle.
	static func isSkipped(_ version: Version?, for bundleIdentifier: String) -> Bool {
		lock.lock()
		defer { lock.unlock() }
		guard let version, let skipped = self.stored()?[bundleIdentifier] else { return false }
		return skipped == self.key(for: version)
	}
	
	/// Marks the given version as skipped.
	static func skip(_ version: Version?, for bundleIdentifier: String) {
		guard let version else { return }
		
		lock.lock()
		// Unreadable stored data is left alone instead of being replaced by a single entry.
		if var values = self.stored() {
			values[bundleIdentifier] = self.key(for: version)
			cache.write(values)
		}
		lock.unlock()
		NotificationCenter.default.post(name: self.didChange, object: nil)
	}
	
	/// Removes a stored skip marker.
	static func reset(for bundleIdentifier: String) {
		lock.lock()
		if var values = self.stored(), values.removeValue(forKey: bundleIdentifier) != nil {
			cache.write(values)
		}
		lock.unlock()
		NotificationCenter.default.post(name: self.didChange, object: nil)
	}
	
	/// All stored skip markers, empty if there are none, or `nil` if the stored value has an unexpected type.
	///
	/// Must be called with the lock held.
	private static func stored() -> [String: String]? {
		return cache.read()
	}
	
	/// A stable representation of the given version.
	private static func key(for version: Version) -> String {
		return "\(version.versionNumber ?? "")|\(version.buildNumber ?? "")"
	}
	
}

/// Observable front end to app list preferences.
struct AppListSettings: Observable {
	
	/// Sorting options available to the app list.
	enum SortOptions: Int, CaseIterable {
		/// Sort based on the date of the the last update, similar to what the App Store does.
		case updateDate = 0
		
		/// Sort alphabetically by app name.
		case name = 1
		
		/// A user-displayable text of the given sort option.
		var displayName: String {
			switch self {
			case .updateDate:
				return NSLocalizedString("DateSortOption", comment: "Update date sorting option. Displayed in menu with title: 'Sort By' -> 'Date'")
			case .name:
				return NSLocalizedString("NameSortOption", comment: "Sorting option to list by app names alphabetically. Displayed in menu with title: 'Sort By' -> 'Name'")
			}
		}
	}
	
	var observers = [UUID : ObservationHandler]()

	private init() {
		// Show everything by default. What Tidemark cannot do for an app is said next to it instead of leaving the app out.
		UserDefaults.standard.register(defaults: [ShowInstalledUpdatesKey: true, IncludeUnsupportedAppsKey: true, IncludeAppsWithLimitedSupportKey: true])
	}
	
	static var shared: AppListSettings = {
		return AppListSettings()
	}()
	
	/// The order the app list should be shown in.
	var sortOrder: SortOptions {
		set {
			set(newValue.rawValue, forKey: SortOptionsKey)
		}
		
		get {
			// Unknown values (old versions, damaged defaults) fall back to the default order instead of crashing.
			SortOptions(rawValue: UserDefaults.standard.integer(forKey: SortOptionsKey)) ?? .updateDate
		}
	}
	
	/// The groups of the app list the user opened, restored on the next launch.
	///
	/// Unlike the other settings this one is only read when the sidebar is set up, so changing it does not notify observers.
	var expandedSections: Set<AppListSnapshot.Section.Kind> {
		set {
			UserDefaults.standard.set(newValue.map(\.rawValue).sorted(), forKey: ExpandedSectionsKey)
		}

		get {
			// Unknown values (damaged defaults, future versions) are left out.
			Set((UserDefaults.standard.stringArray(forKey: ExpandedSectionsKey) ?? []).compactMap(AppListSnapshot.Section.Kind.init(rawValue:)))
		}
	}

	/// Whether installed apps should be visible
	var showInstalledUpdates: Bool {
		set {
			set(newValue, forKey: ShowInstalledUpdatesKey)
		}
		
		get {
			UserDefaults.standard.bool(forKey: ShowInstalledUpdatesKey)
		}
	}
	
	/// Whether ignored apps should be visible
	var showIgnoredUpdates: Bool {
		set {
			set(newValue, forKey: ShowIgnoredUpdatesKey)
		}
		
		get {
			UserDefaults.standard.bool(forKey: ShowIgnoredUpdatesKey)
		}
	}
	
	/// Whether unsupported apps should be visible
	var includeUnsupportedApps: Bool {
		set {
			set(newValue, forKey: IncludeUnsupportedAppsKey)
		}
		
		get {
			UserDefaults.standard.bool(forKey: IncludeUnsupportedAppsKey)
		}
	}
	
	/// Whether apps only partially supported by Latest should be included.
	var includeAppsWithLimitedSupport: Bool {
		set {
			set(newValue, forKey: IncludeAppsWithLimitedSupportKey)
		}
		
		get {
			UserDefaults.standard.bool(forKey: IncludeAppsWithLimitedSupportKey)
		}
	}
	
	
	// MARK: - Utilities
	
	private func set(_ value: Any, forKey key: String) {
		UserDefaults.standard.set(value, forKey: key)
		
		DispatchQueue.main.async {
			self.notify()
		}
	}
	
}
