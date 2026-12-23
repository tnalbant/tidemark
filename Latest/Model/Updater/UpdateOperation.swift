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

		/// Whether the update can still be stopped without leaving the app half replaced.
		var isCancellable: Bool {
			switch self {
			case .pending, .initializing, .downloading, .extracting: true
			case .none, .installing, .error, .cancelling: false
			}
		}
	}
	
	/// How an update was started.
	struct Options: Equatable {
		/// Whether Tidemark started the update by itself, without the user asking for it.
		var isAutomatic = false

		/// The version the update installs, as shown to the user. Only used to describe automatic updates in the log.
		var toVersion: String? = nil
	}

	/// How this update was started.
	let options: Options

	/// Whether Tidemark started the update by itself, without the user asking for it.
	var isAutomatic: Bool { self.options.isAutomatic }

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
	let updateLog: UpdateLog
	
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
	let installedInfoAtStart: UpdateLog.InstalledInfo?
	
	/// Whether the app on disk has another version than when the operation was created.
	var hasInstalledVersionChanged: Bool {
		guard let before = self.installedInfoAtStart, let now = self.infoReader(self.appIdentifier) else { return false }
		return now.version != before.version
	}
	
	/// Initializes the operation with the given app and progress handler.
	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, options: Options = .init()) {
		self.options = options
		self.bundleIdentifier = bundleIdentifier
		self.appIdentifier = appIdentifier
		self.updateLog = .shared
		self.backupStore = .shared
		self.infoReader = UpdateLog.readInstalledInfo(at:)
		self.installedInfoAtStart = UpdateLog.readInstalledInfo(at: appIdentifier)
	}
	
	/// Initializes the operation with a custom log and installed app reader, which tests use.
	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, updateLog: UpdateLog, infoReader: @escaping UpdateLog.InstalledInfoReader, backupStore: AppBackupStore = .shared, options: Options = .init()) {
		self.options = options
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
	/// A failed backup does not stop a manual update. Automatic updates are not installed without one.
	/// - returns: Whether a backup exists now.
	@discardableResult
	func prepareBackup() -> Bool {
		guard self.makesBackup, !self.isCancelled, !self.isFinished else { return false }
		self.backupLock.lock()
		let hasBackup = self.pendingBackup != nil
		self.backupLock.unlock()
		guard !hasBackup else { return true }

		// Copy without holding the lock: `finish()` may run on the main thread meanwhile and must not wait for the copy.
		guard let backup = self.backupStore.prepareBackup(of: self.appIdentifier, bundleIdentifier: self.bundleIdentifier) else { return false }

		self.backupLock.lock()
		let isObsolete = self.isCancelled || self.isFinished || self.pendingBackup != nil
		if !isObsolete { self.pendingBackup = backup }
		self.backupLock.unlock()
		if isObsolete { self.backupStore.discard(backup) }
		return !isObsolete
	}

	/// Whether an outcome of this automatic update was written to the log already.
	private var hasLoggedAutomaticOutcome = false

	/// Writes the outcome of an automatic update that was not installed to the update log, once.
	func logAutomaticOutcome(_ outcome: UpdateLogEntry.Outcome, toVersion: String? = nil) {
		guard self.isAutomatic, let method = self.logMethod else { return }
		self.backupLock.lock()
		let alreadyLogged = self.hasLoggedAutomaticOutcome
		self.hasLoggedAutomaticOutcome = true
		self.backupLock.unlock()
		guard !alreadyLogged else { return }
		// Another developer stays another developer. Everything else can go better the next time.
		if outcome == .blocked { AutoInstallSettings.giveUp(on: self.bundleIdentifier) }

		let name = self.installedInfoAtStart?.name ?? self.appIdentifier.deletingPathExtension().lastPathComponent
		let from = self.installedInfoAtStart.map { UpdateLog.versionString($0.version) } ?? "?"
		self.updateLog.recordNotInstalled(outcome, appURL: self.appIdentifier, appName: name, bundleIdentifier: self.bundleIdentifier, fromVersion: from, toVersion: toVersion ?? self.options.toVersion ?? "?", method: method, isAutomatic: true)
	}

	/// The name of the app for messages.
	var displayName: String {
		self.installedInfoAtStart?.name ?? self.appIdentifier.deletingPathExtension().lastPathComponent
	}

	/// The error an automatic update ends with when the developer could not be verified.
	static func skippedUnverifiedError(appName: String) -> LatestError {
		.custom(title: String(format: NSLocalizedString("UpdateBlockedTitle", value: "%@ was not updated", comment: "Title shown when an update was blocked because of its signature. The parameter is the app name."), appName), description: NSLocalizedString("AutoInstallSkippedUnverifiedError", value: "Tidemark installs updates automatically only when it can confirm the developer's signature.", comment: "Error description when an automatic update was skipped because the developer could not be verified."))
	}

	/// The error an automatic update ends with when no backup could be made.
	static func skippedNoBackupError(appName: String) -> LatestError {
		.custom(title: String(format: NSLocalizedString("UpdateBlockedTitle", value: "%@ was not updated", comment: "Title shown when an update was blocked because of its signature. The parameter is the app name."), appName), description: NSLocalizedString("AutoInstallNoBackupError", value: "Tidemark could not back up the app, so the update was not installed automatically.", comment: "Error description when an automatic update was skipped because no backup could be made."))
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
				if !self.isCancelled { self.logAutomaticOutcome(.failed) }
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
					let automaticName = self.isAutomatic ? self.displayName : nil
					self.updateLog.recordIfInstalled(appURL: self.appIdentifier, bundleIdentifier: self.bundleIdentifier, method: method, before: before, backupID: pending?.id, isAutomatic: self.isAutomatic, reader: self.infoReader, retryDelays: self.recordRetryDelays) { recorded in
						if recorded, let automaticName {
							DispatchQueue.main.async { NotificationCenter.default.post(name: .automaticUpdateDidInstall, object: automaticName) }
						}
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
