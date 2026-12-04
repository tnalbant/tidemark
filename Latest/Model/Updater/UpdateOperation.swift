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
	
	/// Reads the installed app from disk.
	private let infoReader: UpdateLog.InstalledInfoReader
	
	/// The installed app as it was when the operation was created. `nil` if it could not be read.
	private let installedInfoAtStart: UpdateLog.InstalledInfo?
	
	/// Initializes the operation with the given app and progress handler.
	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier) {
		self.bundleIdentifier = bundleIdentifier
		self.appIdentifier = appIdentifier
		self.updateLog = .shared
		self.infoReader = UpdateLog.readInstalledInfo(at:)
		self.installedInfoAtStart = UpdateLog.readInstalledInfo(at: appIdentifier)
	}
	
	/// Initializes the operation with a custom log and installed app reader, which tests use.
	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, updateLog: UpdateLog, infoReader: @escaping UpdateLog.InstalledInfoReader) {
		self.bundleIdentifier = bundleIdentifier
		self.appIdentifier = appIdentifier
		self.updateLog = updateLog
		self.infoReader = infoReader
		self.installedInfoAtStart = infoReader(appIdentifier)
	}
	
	
	// MARK: - Operation sub-classing
	
	override func execute() {
		self.progressState = .initializing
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
			
			self.progressState = .error(error)
		} else {
			// A successfully updated app has a new version on disk, so the update it was showing
			// is no longer valid. Tell the coordinator to read the bundle again.
			if !self.isFinished, !self.isCancelled {
				NotificationCenter.default.post(name: .updateOperationDidFinish, object: self.appIdentifier)
				if let method = self.logMethod, let before = self.installedInfoAtStart {
					self.updateLog.recordIfInstalled(appURL: self.appIdentifier, bundleIdentifier: self.bundleIdentifier, method: method, before: before, reader: self.infoReader)
				}
			}
			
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
