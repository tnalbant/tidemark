//
//  AppLibrary.swift
//  Latest
//
//  Created by Max Langer on 08.01.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

import Foundation

/// Observes the local collection of apps and notifies its owner of changes.
class AppLibrary {
	
	/// The handler to be called when apps change locally.
	typealias UpdateHandler = ([App.Bundle]) -> Void
	let updateHandler: UpdateHandler
	
	/// A list of all application bundles that are available locally. Safe to read from any thread.
	var bundles: [App.Bundle] {
		let directories = lock.withLock { self.directories }
		return directories.flatMap { $0.value.bundles }
	}

	/// Guards `directories`.
	private let lock = NSLock()
	private var directories = [URL: AppDirectory]()
	
	/// Serializes directory setup so two queries never rebuild the observers at the same time.
	private let setupQueue = DispatchQueue(label: "com.tnalbant.Tidemark.AppLibrary")

	/// The locations to read instead of the ones from the settings. Used for testing.
	private let locations: (() -> [URL])?
	
	/// Initializes the library with the given handler for updates.
	init(locations: (() -> [URL])? = nil, handler: @escaping UpdateHandler) {
		self.locations = locations
		self.updateHandler = handler
	}
	
	/// How long to wait after a folder event before the bundles are published, to merge bursts of events.
	static let eventCoalescingDelay: TimeInterval = 2

	private lazy var updateScheduler: DispatchSourceUserDataAdd = {
		let scheduler = DispatchSource.makeUserDataAddSource(queue: .global())
		
		scheduler.setEventHandler() { [weak self] in
			guard let self else { return }
			
			// Multiple content changes can coalesce further updates: events that arrive while this handler sleeps
			// are merged into one more run. The delay does not wait for copies to finish: each directory collects its
			// bundles when the event arrives (`AppDirectory.collectBundles`), this only publishes the latest result.
			// A short pause is enough to merge a burst of events and keeps new or updated apps from showing up late.
			Thread.sleep(forTimeInterval: Self.eventCoalescingDelay)
			
			self.performUpdate()
		}
		
		scheduler.activate()
		return scheduler
	}()

	
	// MARK: - Actions
	
	/// Reads all apps from disk again and hands them to the update handler once, even if nothing changed.
	func startQuery() {
		setupQueue.async { [weak self] in
			self?.readDirectories()
		}
	}
		
	private func readDirectories() {
		let existing = lock.withLock { self.directories }
		let urls = (locations?() ?? directoryStore.URLs).filter { directoryStore.isReachable($0) }

		// New directories collect their bundles while they are created.
		let directories = Self.directoryMap(for: urls, existing: existing) { url in
			let initialCollection = OneShot()
			return AppDirectory(url: url) { [weak self] in
				// The initial collection is published below, together with all others.
				guard !initialCollection.fire() else { return }
				self?.updateScheduler.add(data: 1)
			}
		}
		for (url, directory) in directories where existing[url] === directory {
			directory.refresh()
		}

		lock.withLock { self.directories = directories }
		self.performUpdate()
	}
	
	/// Builds the directory observers for the given locations.
	///
	/// Locations are normalized, so the same folder written twice (for example with a trailing slash) is observed
	/// once instead of trapping. Observers that are still valid are reused; moved or deleted ones are replaced.
	static func directoryMap(for urls: [URL], existing: [URL: AppDirectory], make: (URL) -> AppDirectory) -> [URL: AppDirectory] {
		var result = [URL: AppDirectory]()
		for url in urls {
			let key = url.standardizedFileURL
			guard result[key] == nil else { continue }

			if let directory = existing[key], directory.isValid {
				result[key] = directory
			} else {
				result[key] = make(key)
			}
		}
		return result
	}

	private func performUpdate() {
		updateHandler(bundles)
	}

	
	
	// MARK: - Directory Handling
	
	/// The store handling application directories.
	private lazy var directoryStore = {
		AppDirectoryStore(updateHandler: { [weak self] in self?.startQuery() })
	}()
	
}

/// A flag that can be fired exactly once, from any thread.
final class OneShot: @unchecked Sendable {
	private let lock = NSLock()
	private var hasFired = false

	/// Returns true for the first call only.
	func fire() -> Bool {
		lock.withLock {
			defer { hasFired = true }
			return !hasFired
		}
	}
}
