//
//  UpdateOperation.swift
//  Latest
//
//  Created by Max Langer on 01.07.19.
//  Copyright © 2019 Max Langer. All rights reserved.
//

import Foundation
import os

/// Provides the log channels used throughout the app.
extension Logger {
	
	/// Logs failures that occur while updating apps.
	static let update = Logger(subsystem: "com.tnalbant.Tidemark", category: "update")
	
}

/// The abstract update operation used for updating apps.
class UpdateOperation: StatefulOperation, @unchecked Sendable {
	
	/// Encapsulates different states that may be active during the update process.
	enum ProgressState {
		/// No update is occurring at the moment.
		case none
		
		/// The update is currently waiting to be executed. This may happen due to external constraints like the Mac App Store update queue.
		case pending
		
		/// The download is currently initializing. This may be fetching update information from a server.
		case initializing
		
		/// The new version is currently downloading. Loaded size defines the already downloaded bytes. Total size defines the final size of the download.
		case downloading(loadedSize: Int64, totalSize: Int64)
		
		/// The update is being extracted. The extraction progress is given.
		case extracting(progress: Double)
		
		/// The update is currently installing.
		case installing
		
		/// An error occurred during updating.
		case error(Error)
		
		/// The update is currently being cancelled.
		case cancelling
	}
	
	/// The app that is updated by this operation.
	let bundleIdentifier: String
	
	/// The identifier of the updated app.
	let appIdentifier: App.Bundle.Identifier
	
	/// The handler forwarding the current progress state.
	var progressHandler: UpdateQueue.ProgressHandler? {
		didSet {
			// Notify immediately
			self.progressHandler?(self.appIdentifier)
		}
	}
	
		/// The current update state.
	var progressState: UpdateOperation.ProgressState = .pending {
		didSet {
			self.progressHandler?(self.appIdentifier)
		}
	}

	
	/// Operations sharing a serial group never run at the same time. `nil` means the operation may run alongside any other.
	var serialGroup: String? { nil }
	
	/// How a successful update is recorded in the update log. `nil` means it is not recorded.
	var logMethod: UpdateLogEntry.Method? { nil }
	
	/// The log successful updates are recorded in.
	private let updateLog: UpdateLog
	
	/// The store holding the backup made before the update.
	private let backupStore: AppBackupStore
	
	/// The backup made before the update, until it is committed or discarded.
	private(set) var pendingBackup: AppBackupStore.PendingBackup?
	private let backupLock = NSLock()
	
	/// Whether the app is copied before it is updated. Subclasses may opt out.
	var makesBackup: Bool { self.logMethod != nil }
	
	/// The delays after which an unchanged version is checked again before the update counts as not installed.
	var recordRetryDelays: [TimeInterval] = [5, 30]
	
	/// Reads the installed app from disk.
	private let infoReader: UpdateLog.InstalledInfoReader
	
	/// The installed app as it was when the operation was created. `nil` if it could not be read.
	private let installedInfoAtStart: UpdateLog.InstalledInfo?
	
	/// Initializes the operation with the given app and progress handler.
	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier) {
		self.bundleIdentifier = bundleIdentifier
		self.appIdentifier = appIdentifier
		self.updateLog = .shared
		self.backupStore = .shared
		self.infoReader = UpdateLog.readInstalledInfo(at:)
		self.installedInfoAtStart = UpdateLog.readInstalledInfo(at: appIdentifier)
	}
	
	/// Initializes the operation with a custom log and installed app reader, which tests use.
	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, updateLog: UpdateLog, infoReader: @escaping UpdateLog.InstalledInfoReader, backupStore: AppBackupStore = .shared) {
		self.bundleIdentifier = bundleIdentifier
		self.appIdentifier = appIdentifier
		self.updateLog = updateLog
		self.backupStore = backupStore
		self.infoReader = infoReader
		self.installedInfoAtStart = infoReader(appIdentifier)
	}
	
	
	// MARK: - Operation sub-classing
	
	override func execute() {
		self.progressState = .initializing
	}
	
	/// Copies the installed app so the update can be undone. Synchronous: call it from a background thread.
	/// A failed backup does not stop the update.
	func prepareBackup() {
		guard self.makesBackup, !self.isCancelled, !self.isFinished else { return }
		self.backupLock.lock()
		let hasBackup = self.pendingBackup != nil
		self.backupLock.unlock()
		guard !hasBackup else { return }

		// Copy without holding the lock: `finish()` may run on the main thread meanwhile and must not wait for the copy.
		guard let backup = self.backupStore.prepareBackup(of: self.appIdentifier, bundleIdentifier: self.bundleIdentifier) else { return }

		self.backupLock.lock()
		let isObsolete = self.isCancelled || self.isFinished || self.pendingBackup != nil
		if !isObsolete { self.pendingBackup = backup }
		self.backupLock.unlock()
		if isObsolete { self.backupStore.discard(backup) }
	}
	
	/// Hands out the pending backup, so it is committed or discarded exactly once.
	private func takePendingBackup() -> AppBackupStore.PendingBackup? {
		self.backupLock.lock()
		defer { self.backupLock.unlock() }
		let pending = self.pendingBackup
		self.pendingBackup = nil
		return pending
	}
	
	private func discardPendingBackup() {
		if let pending = self.takePendingBackup() { self.backupStore.discard(pending) }
	}
	
	override func cancel() {
		super.cancel()
		self.progressState = .cancelling
	}
		
	override func finish() {
		if let error = self.error {
			// Updaters may finish an operation more than once, only log the failure the first time.
			if !self.isFinished {
				let message = Self.failureDescription(for: error, appIdentifier: self.appIdentifier)
				Logger.update.error("\(message, privacy: .public)")
			}
			
			self.discardPendingBackup()
			self.progressState = .error(error)
		} else {
			var handedOverBackup = false
			// A successfully updated app has a new version on disk, so the update it was showing
			// is no longer valid. Tell the coordinator to read the bundle again.
			if !self.isFinished, !self.isCancelled {
				NotificationCenter.default.post(name: .updateOperationDidFinish, object: self.appIdentifier)
				if let method = self.logMethod, let before = self.installedInfoAtStart {
					handedOverBackup = true
					let pending = self.takePendingBackup()
					let store = self.backupStore
					self.updateLog.recordIfInstalled(appURL: self.appIdentifier, bundleIdentifier: self.bundleIdentifier, method: method, before: before, backupID: pending?.id, reader: self.infoReader, retryDelays: self.recordRetryDelays) { recorded in
						guard let pending else { return }
						if recorded { store.commit(pending) } else { store.discard(pending) }
					}
				}
			}
			if !handedOverBackup { self.discardPendingBackup() }
			
			self.progressState = .none
		}
		
		super.finish()
	}
	
	/// Builds a log message describing a failed update.
	///
	/// Updaters report errors of varying detail, so the error domain and code are included
	/// alongside the localized description to keep the cause identifiable in the log.
	private static func failureDescription(for error: Error, appIdentifier: App.Bundle.Identifier) -> String {
		let error = error as NSError
		return "Updating \(appIdentifier.path) failed: \(error.localizedDescription) (domain: \(error.domain), code: \(error.code))"
	}
	
}

extension Notification.Name {
	
	/// Posted when an update operation finished successfully.
	///
	/// The notification object is the `App.Bundle.Identifier` of the updated app.
	static let updateOperationDidFinish = Notification.Name("LatestUpdateOperationDidFinish")
	
}
