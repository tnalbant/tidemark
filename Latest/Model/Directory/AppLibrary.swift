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

	/// Initializes the library with the given handler for updates.
	init(handler: @escaping UpdateHandler) {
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
	
	/// Starts the update checking process
	func startQuery() {
		setupQueue.async { [weak self] in
			self?.setupDirectoryObservers()
		}
	}
		
	private func setupDirectoryObservers() {
		let existing = lock.withLock { self.directories }
		let urls = directoryStore.URLs.filter { directoryStore.isReachable($0) }

		// Use a dispatch group for the initial setup to get contents for all directories before gathering apps
		let dispatchGroup: DispatchGroup? = existing.isEmpty ? DispatchGroup() : nil
		
		let directories = Self.directoryMap(for: urls, existing: existing) { url in
			dispatchGroup?.enter()
			let initialCollection = OneShot()
			
			return AppDirectory(url: url) { [weak self] in
				if let dispatchGroup, initialCollection.fire() {
					// Initial mode, notify dispatch group once per directory
					dispatchGroup.leave()
				} else {
					// Schedule update
					self?.updateScheduler.add(data: 1)
				}
			}
		}

		lock.withLock { self.directories = directories }
		
		dispatchGroup?.notify(queue: .global()) { [weak self] in
			// Call update immediately. Using the scheduler delays the update.
			self?.performUpdate()
		}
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
