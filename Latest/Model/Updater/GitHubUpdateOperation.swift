//
//  GitHubUpdateOperation.swift
//  Latest
//

import AppKit
import os

/// The operation installing an app from the asset of a GitHub release.
///
/// The asset is downloaded and unpacked in a private folder. Nothing is installed unless the app inside has the
/// bundle identifier of the installed app, a newer version and a signature the check allows. The installed app is
/// backed up and then moved to the Trash before the new one takes its place. No administrator rights are used.
class GitHubUpdateOperation: UpdateOperation, @unchecked Sendable {

	/// The asset to install.
	let asset: GitHubAsset

	override var logMethod: UpdateLogEntry.Method? { .github }

	/// The most time unpacking may take.
	private let timeout: TimeInterval
	private let workingDirectory: URL
	private let installedSignatureReader: (URL) -> CodeSignatureInfo
	private let candidateSignatureReader: (URL) -> CodeSignatureInfo
	private let isAcceptedByGatekeeper: (URL) -> Bool
	private let versionReader: UpdateLog.InstalledInfoReader
	private let isRunning: (URL) -> Bool
	private let trash: (URL) throws -> URL
	private let notify: (UpdateBlockedNotice) -> Void

	private var download: UpdateArchiveDownloader.Handle?
	private let downloadLock = NSLock()

	/// The result of the signature check.
	private(set) var signatureVerdict: UpdateSignatureVerdict?

	/// `signatureReader` replaces the readers of both signatures. Without it the update is read more thoroughly than the installed app.
	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, asset: GitHubAsset,
		 options: Options = .init(),
		 timeout: TimeInterval = 300,
		 workingDirectory: URL = FileManager.default.temporaryDirectory,
		 updateLog: UpdateLog = .shared,
		 infoReader: @escaping UpdateLog.InstalledInfoReader = UpdateLog.readInstalledInfo(at:),
		 backupStore: AppBackupStore = .shared,
		 signatureReader: ((URL) -> CodeSignatureInfo)? = nil,
		 isAcceptedByGatekeeper: @escaping (URL) -> Bool = GitHubUpdateOperation.isAcceptedByGatekeeper(_:),
		 isRunning: @escaping (URL) -> Bool = GitHubUpdateOperation.isApplicationRunning(at:),
		 trash: @escaping (URL) throws -> URL = GitHubUpdateOperation.moveToTrash(_:),
		 notify: @escaping (UpdateBlockedNotice) -> Void = GitHubUpdateOperation.announce(_:)) {
		self.asset = asset
		self.timeout = timeout
		self.workingDirectory = workingDirectory
		self.installedSignatureReader = signatureReader ?? CodeSignatureInfo.read(at:)
		self.candidateSignatureReader = signatureReader ?? CodeSignatureInfo.readUpdate(at:)
		self.isAcceptedByGatekeeper = isAcceptedByGatekeeper
		self.versionReader = infoReader
		self.isRunning = isRunning
		self.trash = trash
		self.notify = notify
		super.init(bundleIdentifier: bundleIdentifier, appIdentifier: appIdentifier, updateLog: updateLog, infoReader: infoReader, backupStore: backupStore, options: options)
	}


	// MARK: - Helpers

	/// Whether a redirect of the download may be followed: only `https` to GitHub and to the hosts it serves files from.
	static func isAllowedRedirect(_ url: URL) -> Bool {
		guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
		return host == "github.com" || host.hasSuffix(".githubusercontent.com")
	}

	/// Whether an app is open.
	static func isApplicationRunning(at url: URL) -> Bool {
		let target = url.standardizedFileURL
		return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == target }
	}

	/// Whether macOS would let the app run after a download: Apple notarized it and has not revoked its certificate.
	///
	/// Files Tidemark downloads carry no quarantine mark, so macOS does not ask this question by itself.
	static func isAcceptedByGatekeeper(_ app: URL) -> Bool {
		ProcessRunner.run(URL(fileURLWithPath: "/usr/sbin/spctl"), arguments: ["--assess", "--type", "execute", app.path], timeout: 120).succeeded
	}

	/// Moves an item to the Trash and returns where it ended up.
	static func moveToTrash(_ url: URL) throws -> URL {
		var resulting: NSURL?
		try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
		return (resulting as URL?) ?? url
	}

	/// Tells the user, on the main queue, that an update was blocked.
	static func announce(_ notice: UpdateBlockedNotice) {
		DispatchQueue.main.async {
			NotificationCenter.default.post(name: .updateBlockedBySignature, object: notice)
		}
	}

	private static func failure(_ appName: String, _ description: String) -> LatestError {
		.custom(title: String(format: NSLocalizedString("UpdateBlockedTitle", value: "%@ was not updated", comment: "Title shown when an update was blocked because of its signature. The parameter is the app name."), appName), description: description)
	}

	/// What a step of the installation decided.
	private enum Outcome {
		case installed
		case cancelled
		case failed(Error)
	}

	/// Collects the result of the asynchronous download.
	private final class DownloadResult: @unchecked Sendable {
		private let lock = NSLock()
		private var value: Result<URL, InspectionError> = .failure(.downloadFailed("not started"))
		private var lastProgress = Date.distantPast

		func set(_ value: Result<URL, InspectionError>) {
			self.lock.lock()
			self.value = value
			self.lock.unlock()
		}

		var result: Result<URL, InspectionError> {
			self.lock.lock()
			defer { self.lock.unlock() }
			return self.value
		}

		/// Whether progress is reported now, at most four times per second and always at the end.
		func shouldReportProgress(loaded: Int64, total: Int64) -> Bool {
			self.lock.lock()
			defer { self.lock.unlock() }
			let now = Date()
			guard loaded >= total || now.timeIntervalSince(self.lastProgress) >= 0.25 else { return false }
			self.lastProgress = now
			return true
		}
	}


	// MARK: - Operation Overrides

	override func execute() {
		super.execute()

		switch self.install() {
		case .installed, .cancelled:
			self.finish()
		case .failed(let error):
			if self.isCancelled { self.finish() } else { self.finish(with: error) }
		}
	}

	override func cancel() {
		super.cancel()
		self.downloadLock.lock()
		let download = self.download
		self.downloadLock.unlock()
		download?.cancel()
	}


	// MARK: - Installation

	/// Downloads, checks and installs. Synchronous: it runs on the operation's own thread.
	private func install() -> Outcome {
		let name = self.displayName
		let fileManager = FileManager.default
		let target = self.appIdentifier

		guard let installed = self.versionReader(target) else { return .failed(LatestError.updateInfoUnavailable) }

		// 1. Download.
		self.progressState = .downloading(loadedSize: 0, totalSize: max(self.asset.size, 0))
		let downloaded = DownloadResult()
		let finished = DispatchSemaphore(value: 0)
		let handle = UpdateArchiveDownloader.download(from: self.asset.downloadURL, progress: { [weak self, downloaded] loaded, total in
			guard downloaded.shouldReportProgress(loaded: loaded, total: total) else { return }
			self?.progressState = .downloading(loadedSize: loaded, totalSize: total)
		}, allowsRedirect: { Self.isAllowedRedirect($0) }, completion: { result in
			downloaded.set(result)
			finished.signal()
		})
		self.downloadLock.lock()
		self.download = handle
		self.downloadLock.unlock()
		if self.isCancelled { handle.cancel() }
		finished.wait()

		guard case .success(let archive) = downloaded.result else {
			if self.isCancelled { return .cancelled }
			if case .failure(let error) = downloaded.result { Logger.update.error("Download of the update of \(self.bundleIdentifier, privacy: .public) failed: \(error.logDescription, privacy: .public)") }
			return .failed(Self.failure(name, NSLocalizedString("GitHubUpdateDownloadError", value: "The download from GitHub failed.", comment: "Error description when downloading a GitHub release failed.")))
		}
		defer { try? fileManager.removeItem(at: archive.deletingLastPathComponent()) }
		if self.isCancelled { return .cancelled }

		// 2. Unpack into a private folder that is always removed.
		self.progressState = .extracting(progress: 0)
		let folder = self.workingDirectory.appendingPathComponent("TidemarkGitHubUpdate-\(UUID().uuidString)", isDirectory: true)
		defer { try? fileManager.removeItem(at: folder) }
		let candidate: URL
		switch UpdateArchiveInspector.extractApp(archive: archive, bundleIdentifier: self.bundleIdentifier, into: folder, timeout: self.timeout) {
		case .success(let app):
			candidate = app
		case .failure(let error):
			Logger.update.error("Unpacking the update of \(self.bundleIdentifier, privacy: .public) failed: \(error.logDescription, privacy: .public)")
			let description = error == .appNotFound
				? NSLocalizedString("GitHubUpdateAppMissingError", value: "The download does not contain this app.", comment: "Error description when the downloaded GitHub release does not contain the app.")
				: NSLocalizedString("GitHubUpdateUnpackError", value: "The downloaded file could not be opened.", comment: "Error description when the downloaded GitHub release could not be unpacked.")
			return .failed(Self.failure(name, description))
		}
		if self.isCancelled { return .cancelled }

		// 3. The new version has to be newer.
		guard let candidateInfo = UpdateLog.readInstalledInfo(at: candidate), installed.version < candidateInfo.version else {
			return .failed(Self.failure(name, NSLocalizedString("GitHubUpdateNotNewerError", value: "The downloaded version is not newer than the installed one, so nothing was changed.", comment: "Error description when the downloaded GitHub release is not newer than the installed app.")))
		}
		let toVersion = self.options.toVersion ?? UpdateLog.versionString(candidateInfo.version)

		// 4. The signature.
		let candidateSignature = self.candidateSignatureReader(candidate)
		let verdict = UpdateSignatureCheck.evaluate(installed: self.installedSignatureReader(target), candidate: candidateSignature)
		self.signatureVerdict = verdict
		Logger.update.notice("Update of \(self.bundleIdentifier, privacy: .public): \(verdict.logDescription, privacy: .public)")
		if self.isCancelled { return .cancelled }

		var blocking: UpdateSignatureVerdict?
		if verdict.blocksInstall {
			blocking = verdict
		} else if !verdict.allowsAutomaticInstall {
			if self.isAutomatic {
				self.logAutomaticOutcome(.skippedUnverified, toVersion: toVersion)
				return .failed(Self.skippedUnverifiedError(appName: name))
			}
			// Nothing to compare with: a manual update goes on if the new version has a signature of its own.
			if candidateSignature.status != .valid && candidateSignature.status != .adHoc {
				blocking = .candidateInvalid(installed: "")
			}
		}
		if let blocking {
			Logger.update.error("Blocked the update of \(self.bundleIdentifier, privacy: .public): \(blocking.logDescription, privacy: .public)")
			if self.isAutomatic {
				self.logAutomaticOutcome(.blocked, toVersion: toVersion)
			} else {
				let from = self.installedInfoAtStart.map { UpdateLog.versionString($0.version) } ?? UpdateLog.versionString(installed.version)
				self.updateLog.recordBlocked(appURL: target, appName: name, bundleIdentifier: self.bundleIdentifier, fromVersion: from, toVersion: toVersion, method: .github)
				if let message = blocking.blockedMessage { self.notify(UpdateBlockedNotice(appName: name, message: message)) }
			}
			return .failed(blocking.blockedError(appName: name) ?? LatestError.updateInfoUnavailable)
		}

		// Nobody looks at an automatic update, so Apple has to have checked it as well.
		if self.isAutomatic && !self.isAcceptedByGatekeeper(candidate) {
			Logger.update.notice("Automatic update of \(self.bundleIdentifier, privacy: .public) skipped: not accepted by Gatekeeper")
			if self.isCancelled { return .cancelled }
			self.logAutomaticOutcome(.skippedUnverified, toVersion: toVersion)
			return .failed(Self.failure(name, NSLocalizedString("AutoInstallNotNotarizedError", value: "Apple has not checked the new version, so Tidemark did not install it automatically. You can still update it yourself.", comment: "Error description when an automatic update from GitHub was skipped because the new version is not notarized by Apple.")))
		}

		// 5. The folder has to be writable, and the app closed. Administrator rights are never asked for.
		guard fileManager.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
			return .failed(Self.failure(name, NSLocalizedString("GitHubUpdateNotWritableError", value: "Tidemark cannot change the folder of this app. Update the app yourself, or move it to a folder you can write to.", comment: "Error description when the folder of the app is not writable.")))
		}
		guard !self.isRunning(target) else {
			return .failed(self.isAutomatic ? SparkleUpdateOperation.appOpenedError(appName: name) : Self.failure(name, NSLocalizedString("GitHubUpdateAppOpenError", value: "The app is open. Quit it, then update it again.", comment: "Error description when an app must be quit before it is updated.")))
		}

		// 6. The backup.
		let hasBackup = self.prepareBackup()
		if self.isCancelled { return .cancelled }
		if self.isAutomatic && !hasBackup {
			self.logAutomaticOutcome(.skippedNoBackup, toVersion: toVersion)
			return .failed(Self.skippedNoBackupError(appName: name))
		}

		// 7. Replace the app. The old one goes to the Trash, and comes back if the new one cannot be moved.
		self.progressState = .installing
		let trashed: URL
		do {
			trashed = try self.trash(target)
		} catch {
			return .failed(Self.installFailure(name, error))
		}
		do {
			try AppBackupStore.moveApp(from: candidate, to: target)
		} catch {
			try? fileManager.removeItem(at: target)
			try? fileManager.moveItem(at: trashed, to: target)
			return .failed(Self.installFailure(name, error))
		}
		return .installed
	}

	private static func installFailure(_ appName: String, _ error: Error) -> LatestError {
		failure(appName, String(format: NSLocalizedString("GitHubUpdateInstallError", value: "The new version could not be put in place: %@", comment: "Error description when installing a GitHub release failed. The parameter is the underlying reason."), error.localizedDescription))
	}

}
