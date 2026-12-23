//
//  DirectoryObserver.swift
//  Latest
//
//  Created by Max Langer on 02.01.18.
//  Copyright © 2018 Max Langer. All rights reserved.
//

import Cocoa
import os

/// The folder listener listens for changes in the given directory and then runs the update checker on changes
class AppDirectory {
	
	/// The url on which the listener reacts to changes on
	let url : URL
	
	/// The bundles collected within this directory. Safe to read from any thread.
	var bundles: [App.Bundle] {
		lock.withLock { storedBundles }
	}

	/// Whether the directory is still observed. It turns false once the folder is deleted, renamed or unmounted,
	/// because the open descriptor then no longer points at the folder at `url`. Such a directory should be replaced.
	var isValid: Bool {
		lock.withLock { storedIsValid }
	}
	
	typealias UpdateHandler = () -> Void
	
	/// The handler to be called once the directory contents change.
	let handler: UpdateHandler
	
	/// The file system events that cause a new collection of the directory contents.
	static let observedEvents: DispatchSource.FileSystemEvent = [.write, .delete, .rename, .revoke]

	/// Guards `storedBundles` and `storedIsValid`.
	private let lock = NSLock()
	private var storedBundles = [App.Bundle]()
	private var storedIsValid = true

	/// The serial queue on which file system events are handled.
	private let collectionQueue = DispatchQueue(label: "com.tnalbant.Tidemark.AppDirectory")
	
	/// The file system listener. It is absent when the directory cannot be opened.
	private var listener: DispatchSourceFileSystemObject?
	
	/// Initializes the class and resumes the listener automatically
	init(url: URL, updateHandler: @escaping UpdateHandler) {
		self.url = url
		self.handler = updateHandler
		
		resumeTracking()
	}
	
	deinit {
		listener?.cancel()
	}
	
	/// Starts observing the directory and collects its current contents.
	private func resumeTracking() {
		let descriptor = open((self.url as NSURL).fileSystemRepresentation, O_EVTONLY)
		guard descriptor != -1 else {
			Logger.update.error("Unable to open directory \(self.url.path, privacy: .public)")
			lock.withLock { storedIsValid = false }
			// Still report once, so callers waiting for the first collection are not blocked.
			collectBundles()
			return
		}

		let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: Self.observedEvents, queue: collectionQueue)
		source.setEventHandler { [weak self, weak source] in
			guard let self, let source else { return }
			self.handle(events: source.data)
		}
		source.setCancelHandler { close(descriptor) }
		listener = source
		source.activate()

		collectBundles()
	}
	
	/// Reacts to file system events of the observed directory.
	private func handle(events: DispatchSource.FileSystemEvent) {
		if !events.isDisjoint(with: [.delete, .rename, .revoke]) {
			Logger.update.notice("Directory \(self.url.path, privacy: .public) moved or disappeared")
			lock.withLock { storedIsValid = false }
			listener?.cancel()
		}

		collectBundles()
	}

	/// Collects the bundles in the directory and notifies the handler.
	func collectBundles() {
		readBundles()

		// Called outside the lock so the handler can read `bundles` again.
		handler()
	}
	
	/// Reads the bundles again without notifying the handler, and returns when it is done.
	///
	/// The listener only notices changes of the folder itself. Apps in subfolders and apps that replace their own
	/// contents change without it.
	func refresh() {
		// On the queue of the listener, so a slower collection that started earlier cannot overwrite this one.
		collectionQueue.sync { readBundles() }
	}
	
	private func readBundles() {
		let bundles = isValid ? BundleCollector.collectBundles(at: self.url) : []
		lock.withLock { storedBundles = bundles }
	}
	
}
