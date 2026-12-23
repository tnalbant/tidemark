//
//  HomebrewUpdateOperation.swift
//  Latest
//

import Foundation
import os

/// The operation updating apps that are managed by a Homebrew cask.
///
/// Only casks Homebrew already manages are updated. Apps that were installed in another way keep opening the app as before.
class HomebrewUpdateOperation: UpdateOperation, @unchecked Sendable {

	/// The Homebrew cask token of the app.
	private let caskToken: String
	private let brewResolver: (String) -> URL?

	/// How long brew may run before it is terminated.
	static let defaultTimeout: TimeInterval = 15 * 60
	private let timeout: TimeInterval

	override var serialGroup: String? { "homebrew" }

	override var logMethod: UpdateLogEntry.Method? { .homebrew }

	/// Stops the running brew process on cancellation, as long as nothing is installed yet.
	private let cancellation = ProcessRunner.CancellationHandle()

	/// Whether brew replaces the app right now. Stopping it then would leave the app half installed.
	private var isInstalling = false
	private let installLock = NSLock()

	/// Marks the point after which the update cannot be cancelled any more. Returns `false` if it was cancelled before.
	private func beginInstalling() -> Bool {
		self.installLock.lock()
		defer { self.installLock.unlock() }
		guard !self.isCancelled else { return false }
		self.isInstalling = true
		return true
	}

	/// Opens the downloaded archive and reads the signature of the app inside. Tests replace it.
	typealias ArchiveInspector = (_ archive: URL, _ bundleIdentifier: String) -> Result<CodeSignatureInfo, InspectionError>

	private let archiveInspector: ArchiveInspector
	private let installedSignatureReader: (URL) -> CodeSignatureInfo

	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, caskToken: String,
		 timeout: TimeInterval = HomebrewUpdateOperation.defaultTimeout,
		 options: Options = .init(),
		 updateLog: UpdateLog = .shared,
		 infoReader: @escaping UpdateLog.InstalledInfoReader = UpdateLog.readInstalledInfo(at:),
		 backupStore: AppBackupStore = .shared,
		 archiveInspector: @escaping ArchiveInspector = { UpdateArchiveInspector.inspect(archive: $0, bundleIdentifier: $1) },
		 installedSignatureReader: @escaping (URL) -> CodeSignatureInfo = CodeSignatureInfo.read(at:),
		 brewResolver: @escaping (String) -> URL? = { HomebrewUpdateOperation.brewURL(forInstalledCask: $0, requireInstalledVersion: true) }) {
		self.caskToken = caskToken
		self.timeout = timeout
		self.brewResolver = brewResolver
		self.archiveInspector = archiveInspector
		self.installedSignatureReader = installedSignatureReader
		super.init(bundleIdentifier: bundleIdentifier, appIdentifier: appIdentifier, updateLog: updateLog, infoReader: infoReader, backupStore: backupStore, options: options)
	}


	// MARK: - Homebrew

	/// Where Homebrew is installed: Apple silicon or Intel default prefixes.
	private static let prefixes = ["/opt/homebrew", "/usr/local"]

	/// The location of the brew executable, if Homebrew is installed.
	static var brewURL: URL? {
		prefixes.map { URL(fileURLWithPath: $0).appendingPathComponent("bin/brew") }
			.first { FileManager.default.isExecutableFile(atPath: $0.path) }
	}

	/// Whether the token is a valid cask token and can safely be passed to brew.
	static func isValid(caskToken token: String) -> Bool {
		token.range(of: "^[a-z0-9][a-z0-9@._+-]*$", options: .regularExpression) != nil
	}

	/// Whether Homebrew already manages the cask. Homebrew keeps one folder per installed cask in its `Caskroom`.
	static func isInstalled(caskToken token: String, in caskrooms: [URL] = prefixes.map { URL(fileURLWithPath: $0).appendingPathComponent("Caskroom") }) -> Bool {
		guard isValid(caskToken: token) else { return false }
		return caskrooms.contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent(token).path) }
	}

	/// Whether the cask folder holds an installed version, not just an empty or leftover folder.
	///
	/// Homebrew keeps one non-hidden folder per installed version, next to the hidden `.metadata` folder.
	static func hasInstalledVersion(caskToken token: String, in caskroom: URL) -> Bool {
		guard isValid(caskToken: token) else { return false }
		let url = caskroom.appendingPathComponent(token)
		let entries = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
		return entries.contains { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
	}

	/// The tokens of all casks Homebrew manages, from every Homebrew installation.
	static func installedCaskTokens(in caskrooms: [URL] = prefixes.map { URL(fileURLWithPath: $0).appendingPathComponent("Caskroom") }) -> Set<String> {
		var tokens = Set<String>()
		for caskroom in caskrooms {
			let names = (try? FileManager.default.contentsOfDirectory(atPath: caskroom.path)) ?? []
			tokens.formUnion(names.filter { isValid(caskToken: $0) })
		}
		return tokens
	}

	/// Whether Latest can update the app through Homebrew.
	static func canUpdate(caskToken token: String) -> Bool {
		brewURL(forInstalledCask: token) != nil
	}

	/// Select the brew executable belonging to the same installation as the cask.
	///
	/// Scanning only needs to know that the cask folder exists. Right before an upgrade
	/// `requireInstalledVersion` also demands an installed version, because the folder may have
	/// changed or been emptied since the scan (the app could have been removed or replaced by hand).
	static func brewURL(forInstalledCask token: String, prefixes: [String] = prefixes, requireInstalledVersion: Bool = false) -> URL? {
		guard isValid(caskToken: token) else { return nil }
		for prefix in prefixes {
			let root = URL(fileURLWithPath: prefix)
			let brew = root.appendingPathComponent("bin/brew")
			if FileManager.default.isExecutableFile(atPath: brew.path),
			   isInstalled(caskToken: token, in: [root.appendingPathComponent("Caskroom")]),
			   !requireInstalledVersion || hasInstalledVersion(caskToken: token, in: root.appendingPathComponent("Caskroom")) {
				return brew
			}
		}
		return nil
	}

	/// Whether successful brew output says that nothing was upgraded.
	static func indicatesNothingUpgraded(_ output: String) -> Bool {
		let text = output.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		// An upgrade can also mention dependencies that are installed already.
		if text.contains("successfully upgraded") { return false }
		return text.isEmpty || text.contains("not upgrading") || text.contains("already installed") || text.contains("up-to-date") || text.contains("up to date")
	}

	/// The arguments for upgrading the cask. `--greedy` includes apps that update themselves, which Latest lists as well.
	static func upgradeArguments(forCaskToken token: String) -> [String]? {
		isValid(caskToken: token) ? ["upgrade", "--cask", "--greedy", token] : nil
	}


	/// Runs brew for an operation: no update of Homebrew itself or cleanup, never interactive, standard input empty, output and errors merged.
	/// The list of casks is refreshed when it is old. Otherwise brew would not know a version Tidemark just found, and do nothing.
	/// After the timeout brew is terminated, then killed. Cancelling the handle terminates it.
	/// `mergeOutput: false` keeps warnings out of the standard output, for commands whose output is read.
	static func runBrew(_ brew: URL, arguments: [String], timeout: TimeInterval, cancellation: ProcessRunner.CancellationHandle, mergeOutput: Bool = true) -> ProcessRunner.Result {
		var environment = ProcessInfo.processInfo.environment
		environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
		environment["HOMEBREW_FORCE_API_AUTO_UPDATE"] = "1"
		environment["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
		environment["NONINTERACTIVE"] = "1"
		return ProcessRunner.run(brew, arguments: arguments, timeout: timeout, environment: environment, mergeOutput: mergeOutput, cancellation: cancellation)
	}


	// MARK: - Automatic installation

	/// What a step of the automatic preparation decided.
	private enum Preparation {
		case proceed
		case stop(Error)
	}

	/// The error for a brew command that failed.
	private func failure(of result: ProcessRunner.Result, _ what: String) -> Error {
		if let launchError = result.launchError { return launchError }
		let description = result.timedOut
			? NSLocalizedString("HomebrewUpdateTimedOutError", value: "Homebrew took too long and was stopped.", comment: "Error description when brew did not finish in time.")
			: String((result.outputString.isEmpty ? result.errorString : result.outputString).suffix(600))
		Logger.update.error("brew \(what, privacy: .public) failed for \(self.caskToken, privacy: .public)")
		return LatestError.custom(title: NSLocalizedString("HomebrewUpdateFailedError", value: "Homebrew could not update this app", comment: "Error title when updating an app through Homebrew failed."), description: description)
	}

	/// Downloads the new version without installing it. This is the long part, and it can be cancelled at any time.
	private func fetch(brew: URL) -> Preparation {
		let result = Self.runBrew(brew, arguments: ["fetch", "--cask", self.caskToken], timeout: self.timeout, cancellation: self.cancellation)
		if self.isCancelled { return .stop(CancellationError()) }
		guard result.succeeded else { return .stop(self.failure(of: result, "fetch")) }
		return .proceed
	}

	/// Everything an automatic update needs before `brew upgrade`: download, signature comparison and backup.
	/// Nothing is installed unless the developer matches the installed app and a backup exists.
	private func prepareAutomaticInstall(brew: URL) -> Preparation {
		let token = self.caskToken
		let name = self.displayName
		func skipUnverified(_ reason: String) -> Preparation {
			Logger.update.notice("Automatic update of \(token, privacy: .public) skipped: \(reason, privacy: .public)")
			self.logAutomaticOutcome(.skippedUnverified)
			return .stop(Self.skippedUnverifiedError(appName: name))
		}

		// 1. Download the new version without installing it.
		if case .stop(let error) = self.fetch(brew: brew) { return .stop(error) }

		// 2. Find the downloaded file.
		let cache = Self.runBrew(brew, arguments: ["--cache", "--cask", token], timeout: self.timeout, cancellation: self.cancellation, mergeOutput: false)
		if self.isCancelled { return .stop(CancellationError()) }
		guard cache.succeeded else { return .stop(self.failure(of: cache, "cache lookup")) }
		let path = cache.outputString.trimmingCharacters(in: .whitespacesAndNewlines)
		var isDirectory: ObjCBool = false
		let archive = URL(fileURLWithPath: path)
		guard !path.isEmpty, FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
			return skipUnverified("downloaded file not found")
		}

		// 3. Compare the developer of the download with the installed app.
		let verdict: UpdateSignatureVerdict
		switch self.archiveInspector(archive, self.bundleIdentifier) {
		case .success(let candidate):
			verdict = UpdateSignatureCheck.evaluate(installed: self.installedSignatureReader(self.appIdentifier), candidate: candidate)
		case .failure(let error):
			verdict = .unverifiable(reason: error.logDescription)
		}
		if self.isCancelled { return .stop(CancellationError()) }
		self.signatureVerdict = verdict
		if verdict.blocksInstall {
			Logger.update.error("Blocked the update of \(self.bundleIdentifier, privacy: .public): \(verdict.logDescription, privacy: .public)")
			self.logAutomaticOutcome(.blocked)
			return .stop(verdict.blockedError(appName: name) ?? LatestError.updateInfoUnavailable)
		}
		guard verdict.allowsAutomaticInstall else { return skipUnverified(verdict.logDescription) }

		// 4. Make the backup.
		guard self.prepareBackup() else {
			if self.isCancelled { return .stop(CancellationError()) }
			self.logAutomaticOutcome(.skippedNoBackup)
			return .stop(Self.skippedNoBackupError(appName: name))
		}
		return .proceed
	}

	/// The result of the last signature check of an automatic update.
	private(set) var signatureVerdict: UpdateSignatureVerdict?


	// MARK: - Operation Overrides

	override func execute() {
		super.execute()

		guard let brew = brewResolver(caskToken), let arguments = Self.upgradeArguments(forCaskToken: caskToken) else {
			finish(with: LatestError.custom(title: NSLocalizedString("HomebrewNotInstalledError", value: "Homebrew cask is not installed", comment: "Error title when the managed cask is no longer installed."), description: nil))
			return
		}

		// Homebrew does not report how far the download is.
		progressState = .downloading(loadedSize: 0, totalSize: 0)

		if !isCancelled {
			switch isAutomatic ? prepareAutomaticInstall(brew: brew) : fetch(brew: brew) {
			case .proceed:
				break
			case .stop(let error):
				if isCancelled {
					finish()
				} else {
					finish(with: error)
				}
				return
			}
		}

		if !isCancelled { prepareBackup() }

		guard beginInstalling() else {
			finish()
			return
		}
		progressState = .installing
		let result = Self.runBrew(brew, arguments: arguments, timeout: timeout, cancellation: .init())
		if let launchError = result.launchError {
			finish(with: launchError)
			return
		}
		let timedOut = result.timedOut
		if timedOut {
			Logger.update.error("Homebrew did not finish updating \(self.caskToken, privacy: .public) in time, terminating it")
		}
		let output = result.outputString

		if timedOut {
			finish(with: LatestError.custom(title: NSLocalizedString("HomebrewUpdateFailedError", value: "Homebrew could not update this app", comment: "Error title when updating an app through Homebrew failed."), description: NSLocalizedString("HomebrewUpdateTimedOutError", value: "Homebrew took too long and was stopped.", comment: "Error description when brew did not finish in time.")))
		} else if isCancelled {
			// A cancelled update is not an update: finishing without an error, and `UpdateOperation` does not announce a cancelled operation as updated.
			finish()
		} else if result.status == 0 {
			if Self.indicatesNothingUpgraded(output) {
				Logger.update.notice("Homebrew finished without upgrading \(self.caskToken, privacy: .public): \(String(output.suffix(300)), privacy: .public)")
				// Homebrew reports this as a success, but the user asked for an update and has to know there was none.
				if !output.isEmpty, !hasInstalledVersionChanged {
					finish(with: LatestError.custom(title: NSLocalizedString("HomebrewUpdateFailedError", value: "Homebrew could not update this app", comment: "Error title when updating an app through Homebrew failed."), description: NSLocalizedString("HomebrewNothingUpgradedError", value: "Homebrew considers this app up to date, so nothing was changed. Its list can lag behind for a while. Try again later.", comment: "Error description when Homebrew finished without updating the app.")))
					return
				}
			}
			finish()
		} else {
			finish(with: LatestError.custom(title: NSLocalizedString("HomebrewUpdateFailedError", value: "Homebrew could not update this app", comment: "Error title when updating an app through Homebrew failed."), description: String(output.suffix(600))))
		}
	}

	override func cancel() {
		self.installLock.lock()
		defer { self.installLock.unlock() }
		guard !self.isInstalling else { return }
		super.cancel()
		cancellation.cancel()
	}

}
