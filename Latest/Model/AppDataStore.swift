//
//  AppCollection.swift
//  Latest
//
//  Created by Max Langer on 15.08.18.
//  Copyright © 2018 Max Langer. All rights reserved.
//

import Foundation

/// An interface for objects providing apps.
protocol AppProviding {
	
	/// Returns a list of apps with available updates that can be updated from within Latest.
	var updatableApps: [App] { get }

	/// Returns all apps with an available update, including apps that need an external updater.
	var appsWithUpdates: [App] { get }

	/// Returns the apps with updates that are visible in the list with the current settings.
	var visibleAppsWithUpdates: [App] { get }

	/// Returns the number of apps with an available update that the current list settings hide.
	var hiddenUpdateCount: Int { get }

	/// Returns the number of apps in `visibleAppsWithUpdates`, without building and sorting that list.
	var visibleUpdateCount: Int { get }
	
	/// The handler for notifying observers about changes to the update state.
	typealias ObserverHandler = (_ newValue: [App]) -> Void

	/// Adds the observer if it is not already registered.
	func addObserver(_ observer: NSObject, handler: @escaping ObserverHandler)
	
	/// Removes the observer.
	func removeObserver(_ observer: NSObject)
	
	/// Sets the ignored state for the given app.
	func setIgnoredState(_ ignored: Bool, for app: App)
	
}

/// The collection handling app bundles alongside there update representations.
class AppDataStore: AppProviding {
	
	/// The queue on which updates to the collection are being performed.
	private var updateQueue = DispatchQueue(label: "DataStoreQueue")

	/// Refreshes the observers when a snooze starts, is cancelled or ends.
	private var snoozeWatcher: SnoozeExpiryWatcher?
	private var skipObserver: NSObjectProtocol?
	
	
	init() {
		self.updateScheduler = DispatchSource.makeUserDataAddSource(queue: .global())
		self.setupScheduler()

		// Snoozes ending or changing alter the pending updates without any app changing.
		self.snoozeWatcher = SnoozeExpiryWatcher { [weak self] in self?.scheduleFilterUpdate() }
		self.skipObserver = NotificationCenter.default.addObserver(forName: SkippedVersions.didChange, object: nil, queue: nil) { [weak self] _ in self?.scheduleFilterUpdate() }
	}

	deinit {
		if let skipObserver { NotificationCenter.default.removeObserver(skipObserver) }
		updateScheduler.cancel()
	}

	
	// MARK: - Delegate Scheduling

	/// Schedules an update notification.
	private let updateScheduler: DispatchSourceUserDataAdd
	
	/// Sets up the scheduler.
	private func setupScheduler() {
		// Delay notifying observers to only let that notification occur in a certain interval
		// Weak, not unowned: the event can still fire after the store is gone, which crashed with unowned.
		updateScheduler.setEventHandler() { [weak self] in
			guard let self else { return }
			self.updateQueue.sync {
				let apps = Array(self.apps)
				self.notifyObservers(apps)
			}
		
			// Delay the next call for 0.6 seconds
			Thread.sleep(forTimeInterval: 0.6)
		}
		
		updateScheduler.activate()
	}
	
	/// Schedules an filter update and notifies observers of the updated app list
	private func scheduleFilterUpdate() {
		self.updateScheduler.add(data: 1)
	}
	
	
	// MARK: - App Providing
	
	/// The collection holding all apps that have been found.
	private(set) var apps = Set<App>() {
		didSet {
			// Schedule an update for observers
			self.scheduleFilterUpdate()
		}
	}
	
	/// A subset of apps that can be updated. Ignored apps, skipped versions and snoozed updates are not part of this list.
	var updatableApps: [App] {
		updateQueue.sync {
			return self.apps.filter({ $0.isPendingUpdate && $0.usesBuiltInUpdater })
		}
	}

	/// All apps with an available update, excluding ignored apps, skipped versions and snoozed updates.
	var appsWithUpdates: [App] {
		updateQueue.sync {
			return self.apps.filter({ $0.isPendingUpdate })
		}
	}

	/// All apps with an available update that are visible in the app list.
	var visibleAppsWithUpdates: [App] {
		updateQueue.sync {
			return self.apps
				.filter({ $0.isPendingUpdate && $0.isVisible() })
				.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
		}
	}
		
	/// The number of apps with an available update that are filtered out of the app list by the current settings.
	var hiddenUpdateCount: Int {
		updateQueue.sync {
			return self.apps.filter({ $0.isPendingUpdate && !$0.isVisible() }).count
		}
	}
		
	/// The number of apps with an available update that are visible in the app list.
	///
	/// Badges and titles only need the count, so this skips the array and the sort of `visibleAppsWithUpdates`.
	var visibleUpdateCount: Int {
		updateQueue.sync {
			return self.apps.reduce(0) { count, app in
				app.isPendingUpdate && app.isVisible() ? count + 1 : count
			}
		}
	}
	
	/// The number of apps that are probably outdated, although nothing checks them.
	var probablyOutdatedCount: Int {
		updateQueue.sync {
			return self.apps.reduce(0) { $1.isProbablyOutdated && !$1.isIgnored ? $0 + 1 : $0 }
		}
	}
	
	/// Updates the store with the given set of app bundles.
	///
	/// It returns a set with matching app objects, containing the given bundles with their associated updates.
	func set(appBundles: Set<App.Bundle>) -> Set<App> {
		self.updateQueue.sync {
			let oldApps = self.apps
			self.apps = Set(appBundles.map({ bundle in
				if let app = oldApps.first(where: { $0.identifier == bundle.identifier }) {
					return app.with(bundle: bundle)
				}
				
				return App(bundle: bundle, update: nil, isIgnored: self.isIdentifierIgnored(bundle.bundleIdentifier))
			}))
			
			return self.apps.subtracting(oldApps)
		}
	}
	
	/// Sets the given update for the given bundle and returns the combined object.
	/// Returns `nil` when the app disappeared from the library while the check was running, or when the
	/// result is stale: the bundle on disk changed (e.g. the app was updated) after the check started.
	func set(_ update: Result<App.Update, Error>?, for bundle: App.Bundle) -> App? {
		self.updateQueue.sync {
			guard let oldApp = self.apps.first(where: { $0.identifier == bundle.identifier }) else {
				return nil
			}
			
			// The stored bundle comes from the latest library refresh. If its version differs from the bundle the
			// check started with, the result describes an outdated installation and must not overwrite it.
			guard oldApp.version == bundle.version else {
				return nil
			}
			
			let app = App(bundle: bundle, update: update, isIgnored: oldApp.isIgnored)
			self.update(app)
			
			return app
		}
	}
	
	/// Replaces an existing app entry in the data store with the given one.
	private func update(_ app: App) {
		if let oldApp = self.apps.first(where: { $0.identifier == app.identifier }) {
			self.apps.remove(oldApp)
		}
		
		self.apps.insert(app)
	}
	
	
	// MARK: - Ignoring Apps
	
	/// The key for storing a list of ignored apps.
	private static let IgnoredAppsKey = "IgnoredAppsKey"

	/// Returns whether the given identifier is marked as ignored.
	private func isIdentifierIgnored(_ identifier: String) -> Bool {
		return self.ignoredAppIdentifiers.contains(identifier)
	}
	
	/// Sets the ignored state of the given app.
	func setIgnoredState(_ ignored: Bool, for app: App) {
		var ignoredApps = self.ignoredAppIdentifiers
		
		if ignored {
			ignoredApps.insert(app.bundleIdentifier)
		} else {
			ignoredApps.remove(app.bundleIdentifier)
		}

		UserDefaults.standard.set(Array(ignoredApps), forKey: Self.IgnoredAppsKey)

		// An ignored app belongs to the Ignored section, a snooze would only linger.
		if ignored {
			SnoozedUpdates.cancel(app.bundleIdentifier)
		}
		
		updateQueue.sync {
			self.update(app.with(ignoredState: ignored))
		}
	}
	
	/// Returns the identifiers of ignored apps.
	private var ignoredAppIdentifiers: Set<String> {
		return Self.ignoredBundleIdentifiers
	}
	
	/// The identifiers of ignored apps, also of apps that are not installed any more.
	static var ignoredBundleIdentifiers: Set<String> {
		return Set((UserDefaults.standard.array(forKey: Self.IgnoredAppsKey) as? [String]) ?? [])
	}
	
	/// Stops ignoring every app with the given bundle identifier, installed or not.
	func stopIgnoring(_ bundleIdentifier: String) {
		UserDefaults.standard.set(Array(Self.ignoredBundleIdentifiers.subtracting([bundleIdentifier])), forKey: Self.IgnoredAppsKey)
		updateQueue.sync {
			for app in self.apps where app.bundleIdentifier == bundleIdentifier && app.isIgnored {
				self.update(app.with(ignoredState: false))
			}
		}
	}

		
	// MARK: - Observer Handling
	
	/// A mapping of observers associated with apps.
	private var observers = [NSObject: ObserverHandler]()
	
	/// Adds the observer if it is not already registered.
	func addObserver(_ observer: NSObject, handler: @escaping ObserverHandler) {
		DispatchQueue.main.async {
			guard !self.observers.keys.contains(observer) else { return }
			self.observers[observer] = handler
				
			self.updateQueue.sync {
				// Call handler immediately to propagate initial state
				let apps = Array(self.apps)
				DispatchQueue.main.async {
					handler(apps)
				}
			}
		}
	}
	
	/// Removes the observer.
	func removeObserver(_ observer: NSObject) {
		DispatchQueue.main.async {
			self.observers.removeValue(forKey: observer)
		}
	}
		
	/// Notifies observers about state changes.
	private func notifyObservers(_ apps: [App]) {
		DispatchQueue.main.async {
			self.observers.forEach { (key: NSObject, handler: ObserverHandler) in
				handler(apps)
			}
		}
	}
		
}
