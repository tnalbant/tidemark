//
//  SparkleUpdateOperation.swift
//  Latest
//
//  Created by Max Langer on 01.07.19.
//  Copyright © 2019 Max Langer. All rights reserved.
//

import AppKit
import Sparkle
import os

/// The operation updating Sparkle apps.
class SparkleUpdateOperation: UpdateOperation, @unchecked Sendable {
	
	/// The updater used to update this app.
	private var updater: SPUUpdater?
	
	// Callback to be called when the operation has been cancelled
	fileprivate var cancellationCallback: (() -> Void)?
	
	override var logMethod: UpdateLogEntry.Method? { .sparkle }

	/// Schedules an progress update notification.
	private let progressScheduler: DispatchSourceUserDataAdd
	
	/// Initializes the operation with the given Sparkle app and handler
	override init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier) {
		self.progressScheduler = DispatchSource.makeUserDataAddSource(queue: .global())
		super.init(bundleIdentifier: bundleIdentifier, appIdentifier: appIdentifier)
		self.startProgressScheduler()
	}

	/// Initializes the operation with a custom log, installed app reader and backup store, which tests use.
	override init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, updateLog: UpdateLog, infoReader: @escaping UpdateLog.InstalledInfoReader, backupStore: AppBackupStore) {
		self.progressScheduler = DispatchSource.makeUserDataAddSource(queue: .global())
		super.init(bundleIdentifier: bundleIdentifier, appIdentifier: appIdentifier, updateLog: updateLog, infoReader: infoReader, backupStore: backupStore)
		self.startProgressScheduler()
	}

	private func startProgressScheduler() {
		// Delay notifying observers to only let that notification occur in a certain interval
		self.progressScheduler.setEventHandler() { [weak self] in
			guard let self = self else { return }
			
			// Notify the progress state
			self.progressState = .downloading(loadedSize: Int64(self.receivedLength), totalSize: Int64(self.expectedContentLength))

			// Delay the next call for 1 second
			Thread.sleep(forTimeInterval: 1)
		}
		
		self.progressScheduler.activate()
	}
	
	
	// MARK: - Operation Overrides
	
	override func execute() {
		super.execute()
		
		// Gather app and app bundle
		guard let bundle = Sparke.hostBundle(at: self.appIdentifier) else {
			self.finish(with: LatestError.updateInfoUnavailable)
			return
		}
		
		DispatchQueue.main.async {
			// Instantiate a new updater that performs the update
			let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: self, delegate: self)
			
			do {
				try updater.start()
			} catch let error {
				self.finish(with: error)
			}
			
			updater.checkForUpdates()
			
			self.updater = updater
		}
	}
	
	override func cancel() {
		super.cancel()
		
		self.signatureDownloadLock.lock()
		let download = self.signatureDownload
		self.signatureDownloadLock.unlock()
		download?.cancel()
		
		self.cancellationCallback?()
		self.finish()
	}
	
	override func finish() {
		// Cleanup updater
		self.updater = nil
		
		super.finish()
	}
	
	
	// MARK: - Signature check
	
	/// Everything the signature check needs to know about the update.
	struct SignatureCheckRequest {
		let archiveURL: URL?
		/// Whether there is no archive Tidemark could inspect (information only update or package installer).
		let isInformationOnly: Bool
		/// The version the update would install, as shown to the user.
		let toVersion: String
	}
	
	/// Replaces the real check, which downloads the update. Tests use it.
	var signatureCheck: ((SignatureCheckRequest) -> UpdateSignatureVerdict)?
	
	/// The result of the last signature check.
	private(set) var signatureVerdict: UpdateSignatureVerdict?
	
	private var signatureDownload: UpdateArchiveDownloader.Handle?
	private let signatureDownloadLock = NSLock()
	
	
	// MARK: - Downloading
	
	/// The estimated total length of the downloaded app bundle.
	fileprivate var expectedContentLength: UInt64 = 0

	/// The length of already downloaded data.
	fileprivate var receivedLength: UInt64 = 0
	
	
	// MARK: - Installation
	
	/// Whether the app is open.
	fileprivate var isAppOpen = false
	
	/// One instance of the currently updating application.
	fileprivate var runningApplication: NSRunningApplication? {
		let appURL = self.appIdentifier.standardizedFileURL
		return NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.standardizedFileURL == appURL })
	}

}

// MARK: - Driver Implementation
extension SparkleUpdateOperation: SPUUserDriver {
	
	// MARK: - Preparing Update
	
	func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
		reply(.init(automaticUpdateChecks: false, sendSystemProfile: false))
	}
	
	func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
		self.progressState = .initializing
	}
	
	func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
		guard !self.isCancelled else {
			reply(.dismiss)
			return
		}
		
		let request = SignatureCheckRequest(
			archiveURL: appcastItem.fileURL,
			isInformationOnly: appcastItem.isInformationOnlyUpdate || appcastItem.installationType != "application",
			toVersion: appcastItem.displayVersionString.isEmpty ? appcastItem.versionString : appcastItem.displayVersionString
		)
		self.prepareInstallation(for: request) { shouldInstall in
			reply(shouldInstall ? .install : .dismiss)
		}
	}
	
	/// Checks the update and gets everything ready that must happen before it is installed, away from the main thread.
	/// Sparkle may install right after extraction without asking again, so this is the last point to act.
	///
	/// `reply` runs on the main thread. A blocked update is dismissed first, then the operation finishes with the error.
	func prepareInstallation(for request: SignatureCheckRequest, reply: @escaping (Bool) -> Void) {
		DispatchQueue.global(qos: .userInitiated).async {
			let verdict = (self.signatureCheck ?? self.defaultSignatureCheck)(request)
			self.signatureVerdict = verdict
			
			let blocks = verdict.blocksInstall && !self.isCancelled
			if blocks {
				Logger.update.error("Blocked the update of \(self.bundleIdentifier, privacy: .public): \(verdict.logDescription, privacy: .public)")
			} else {
				Logger.update.notice("Update of \(self.bundleIdentifier, privacy: .public): \(verdict.logDescription, privacy: .public)")
				self.prepareBackup()
			}
			
			DispatchQueue.main.async {
				reply(!blocks && !self.isCancelled)
				if blocks { self.finishBlocked(verdict: verdict, request: request) }
			}
		}
	}
	
	/// Logs the blocked update, tells the user and finishes the operation with an error.
	private func finishBlocked(verdict: UpdateSignatureVerdict, request: SignatureCheckRequest) {
		let name = self.installedInfoAtStart?.name ?? self.appIdentifier.deletingPathExtension().lastPathComponent
		let from = self.installedInfoAtStart.map { UpdateLog.versionString($0.version) } ?? "?"
		self.updateLog.recordBlocked(appURL: self.appIdentifier, appName: name, bundleIdentifier: self.bundleIdentifier, fromVersion: from, toVersion: request.toVersion, method: .sparkle)
		if let message = verdict.blockedMessage {
			NotificationCenter.default.post(name: .updateBlockedBySignature, object: UpdateBlockedNotice(appName: name, message: message))
		}
		self.finish(with: verdict.blockedError(appName: name) ?? LatestError.updateInfoUnavailable)
	}
	
	/// Downloads and inspects the update, then compares its signature with the installed app. Synchronous.
	private func defaultSignatureCheck(_ request: SignatureCheckRequest) -> UpdateSignatureVerdict {
		guard let url = request.archiveURL, !request.isInformationOnly else { return .unverifiable(reason: "no downloadable archive") }
		
		let finished = DispatchSemaphore(value: 0)
		var outcome: Result<URL, InspectionError> = .failure(.downloadFailed("not started"))
		let download = UpdateArchiveDownloader.download(from: url, progress: { [weak self] loaded, total in
			self?.progressState = .downloading(loadedSize: loaded, totalSize: total)
		}, completion: { result in
			outcome = result
			finished.signal()
		})
		self.signatureDownloadLock.lock()
		self.signatureDownload = download
		self.signatureDownloadLock.unlock()
		if self.isCancelled { download.cancel() }
		finished.wait()
		
		guard case .success(let archive) = outcome else {
			if case .failure(let error) = outcome { return .unverifiable(reason: error.logDescription) }
			return .unverifiable(reason: "download failed")
		}
		defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }
		
		switch UpdateArchiveInspector.inspect(archive: archive, bundleIdentifier: self.bundleIdentifier) {
		case .success(let candidate):
			return UpdateSignatureCheck.evaluate(installed: CodeSignatureInfo.read(at: self.appIdentifier), candidate: candidate)
		case .failure(let error):
			return .unverifiable(reason: error.logDescription)
		}
	}
		
	func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
		self.finish(with: error)
		acknowledgement()
	}
	
	func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
		self.finish(with: error)
		acknowledgement()
	}
	
	func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {		
		acknowledgement()
		self.finish()
	}
	
	func showUpdateInFocus() {
		// Noop
	}

	func showDownloadInitiated(cancellation: @escaping () -> Void) {
		if self.isCancelled {
			cancellation()
			return
		}

		self.cancellationCallback = cancellation
	}
	
	// MARK: - Downloading Update
	
	func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
		// This should be only called once per download. If it Uis called more than once, reset the progress
		self.expectedContentLength = expectedContentLength
		self.receivedLength = 0
		
		self.scheduleProgressHandler()
	}
	
	func showDownloadDidReceiveData(ofLength length: UInt64) {
		self.receivedLength += length

		// Expected content length may be wrong, adjust if needed
		self.expectedContentLength = max(self.expectedContentLength, self.receivedLength)
		
		self.scheduleProgressHandler()
	}
	
	private func scheduleProgressHandler() {
		self.progressScheduler.add(data: 1)
	}

	
	// MARK: - Installing Update
	
	func showDownloadDidStartExtractingUpdate() {
		self.progressState = .extracting(progress: 0)
	}
	
	func showExtractionReceivedProgress(_ progress: Double) {
		self.progressState = .extracting(progress: progress)
	}
	
	func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
		// Check whether app is open
		self.isAppOpen = self.runningApplication != nil
		
		// `.dismiss` at this stage still installs the update once the app quits, `.skip` cancels the installation.
		reply(self.isCancelled ? .skip : .install)
	}
	
	func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
		self.progressState = .installing
	}
		

	// MARK: - Ignored Methods
	
	func showCanCheck(forUpdates canCheckForUpdates: Bool) {}
	func dismissUserInitiatedUpdateCheck() {}
	func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
	func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
	func showSendingTerminationSignal() {}
	func dismissUpdateInstallation() {}
	
}

extension SparkleUpdateOperation: SPUUpdaterDelegate {
	
	func feedURLString(for updater: SPUUpdater) -> String? {
		// We can try to supply a valid feed as addition to Sparkle's own methods.
		// For some cases (like DevMate) Sparkle fails to retrieve an appcast by itself.
		return Sparke.feedURL(from: updater.hostBundle)?.absoluteString
	}
	
	func allowedChannels(for updater: SPUUpdater) -> Set<String> {
		return Sparke.allowedChannels
	}

}
