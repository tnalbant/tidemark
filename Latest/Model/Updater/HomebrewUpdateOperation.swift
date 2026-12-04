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

	/// The running brew process, kept for cancellation.
	private var process: Process?
	private let processLock = NSLock()

	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, caskToken: String,
		 timeout: TimeInterval = HomebrewUpdateOperation.defaultTimeout,
		 brewResolver: @escaping (String) -> URL? = { HomebrewUpdateOperation.brewURL(forInstalledCask: $0, requireInstalledVersion: true) }) {
		self.caskToken = caskToken
		self.timeout = timeout
		self.brewResolver = brewResolver
		super.init(bundleIdentifier: bundleIdentifier, appIdentifier: appIdentifier)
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
		return text.isEmpty || text.contains("not upgrading") || text.contains("already installed") || text.contains("up-to-date") || text.contains("up to date")
	}

	/// The arguments for upgrading the cask. `--greedy` includes apps that update themselves, which Latest lists as well.
	static func upgradeArguments(forCaskToken token: String) -> [String]? {
		isValid(caskToken: token) ? ["upgrade", "--cask", "--greedy", token] : nil
	}


	// MARK: - Operation Overrides

	override func execute() {
		super.execute()

		guard let brew = brewResolver(caskToken), let arguments = Self.upgradeArguments(forCaskToken: caskToken) else {
			finish(with: LatestError.custom(title: NSLocalizedString("HomebrewNotInstalledError", value: "Homebrew cask is not installed", comment: "Error title when the managed cask is no longer installed."), description: nil))
			return
		}

		progressState = .installing
		let process = Process()
		process.executableURL = brew
		process.arguments = arguments

		var environment = ProcessInfo.processInfo.environment
		environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
		environment["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
		environment["NONINTERACTIVE"] = "1"
		process.environment = environment

		// Output and errors share one pipe, which is drained while brew runs, so a chatty brew can never block on a full pipe.
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe
		// brew must never wait for input (for example a sudo password prompt).
		process.standardInput = FileHandle.nullDevice

		let buffer = OutputBuffer()
		let reachedEOF = DispatchSemaphore(value: 0)
		pipe.fileHandleForReading.readabilityHandler = { handle in
			let data = handle.availableData
			if data.isEmpty {
				handle.readabilityHandler = nil
				reachedEOF.signal()
			} else {
				buffer.append(data)
			}
		}

		let exited = DispatchSemaphore(value: 0)
		process.terminationHandler = { _ in exited.signal() }

		if !isCancelled { prepareBackup() }

		processLock.lock()
		if isCancelled {
			processLock.unlock()
			pipe.fileHandleForReading.readabilityHandler = nil
			finish()
			return
		}
		do {
			try process.run()
			self.process = process
			processLock.unlock()
		} catch {
			processLock.unlock()
			pipe.fileHandleForReading.readabilityHandler = nil
			finish(with: error)
			return
		}

		var timedOut = false
		if exited.wait(timeout: .now() + timeout) == .timedOut {
			timedOut = true
			Logger.update.error("Homebrew did not finish updating \(self.caskToken, privacy: .public) in time, terminating it")
			process.terminate()
			if exited.wait(timeout: .now() + 5) == .timedOut {
				kill(process.processIdentifier, SIGKILL)
				_ = exited.wait(timeout: .now() + 5)
			}
		}

		// Collect what is left in the pipe, without waiting for stray child processes that keep it open.
		_ = reachedEOF.wait(timeout: .now() + 2)
		pipe.fileHandleForReading.readabilityHandler = nil
		let output = buffer.string

		processLock.lock()
		self.process = nil
		processLock.unlock()

		if timedOut {
			finish(with: LatestError.custom(title: NSLocalizedString("HomebrewUpdateFailedError", value: "Homebrew could not update this app", comment: "Error title when updating an app through Homebrew failed."), description: NSLocalizedString("HomebrewUpdateTimedOutError", value: "Homebrew took too long and was stopped.", comment: "Error description when brew did not finish in time.")))
		} else if isCancelled {
			// A cancelled update is not an update: finishing without an error, and `UpdateOperation` does not announce a cancelled operation as updated.
			finish()
		} else if process.terminationStatus == 0 {
			if Self.indicatesNothingUpgraded(output) {
				Logger.update.notice("Homebrew finished without upgrading \(self.caskToken, privacy: .public): \(String(output.suffix(300)), privacy: .public)")
			}
			finish()
		} else {
			finish(with: LatestError.custom(title: NSLocalizedString("HomebrewUpdateFailedError", value: "Homebrew could not update this app", comment: "Error title when updating an app through Homebrew failed."), description: String(output.suffix(600))))
		}
	}

	override func cancel() {
		super.cancel()
		processLock.lock()
		if let process, process.isRunning { process.terminate() }
		processLock.unlock()
	}

}

/// A thread safe buffer for process output.
private final class OutputBuffer: @unchecked Sendable {
	private let lock = NSLock()
	private var data = Data()

	func append(_ chunk: Data) {
		lock.lock()
		data.append(chunk)
		lock.unlock()
	}

	var string: String {
		lock.lock()
		defer { lock.unlock() }
		return String(decoding: data, as: UTF8.self)
	}
}
