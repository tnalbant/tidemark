//
//  UpdateLog.swift
//  Latest
//

import Foundation
import os

/// One update that Tidemark installed.
struct UpdateLogEntry: Codable, Equatable, Identifiable {

	/// The updater that installed the update.
	enum Method: String, Codable {
		case sparkle, homebrew, github

		/// The localized name of the updater.
		var title: String {
			switch self {
			case .sparkle: NSLocalizedString("SparkleSource", value: "Sparkle", comment: "Source badge for apps updated through Sparkle.")
			case .homebrew: NSLocalizedString("HomebrewSource", value: "Homebrew", comment: "The source name of apps checked via the Homebrew package manager.")
			case .github: NSLocalizedString("GitHubSource", value: "GitHub", comment: "Source badge for apps checked through a GitHub repository.")
			}
		}
	}

	/// What happened to the update afterwards. `nil` means it was installed and still is.
	enum Outcome: String, Codable {
		/// The earlier version was restored from the backup.
		case restored
		/// The update was not installed, because its signature did not match the installed app.
		case blocked
		/// An automatic update was not installed because the developer could not be verified.
		case skippedUnverified
		/// An automatic update was not installed because no backup could be made.
		case skippedNoBackup
		/// An automatic update failed.
		case failed
	}

	let id: UUID
	let date: Date
	let appName: String
	let bundleIdentifier: String
	/// The file path of the app. Only stored locally.
	let appPath: String
	let fromVersion: String
	let toVersion: String
	let method: Method
	/// The backup of the version before this update, if one was made.
	var backupID: UUID? = nil
	var outcome: Outcome? = nil
	/// Whether Tidemark started the update by itself. `nil` for entries written before automatic installs existed.
	var isAutomatic: Bool? = nil

	/// The name of the app in the Finder. Older entries carry the name the app gives itself.
	var displayName: String { App.Bundle.finderName(at: URL(fileURLWithPath: self.appPath, isDirectory: true)) }

	/// The versions as "1.2 → 1.3".
	var compactVersions: String {
		String(format: NSLocalizedString("CompactVersionFormat", value: "%1$@ → %2$@", comment: "Text for the current and the new version number, e.g. '1.2.2 → 1.2.3'. Has two parameters, the first being the current version, the second being the next version."), self.fromVersion, self.toVersion)
	}
}

extension Notification.Name {

	/// Posted on the main queue after the update log changed.
	static let updateLogDidChange = Notification.Name("LatestUpdateLogDidChange")

}

/// A persistent, capped log of the updates Tidemark installed.
final class UpdateLog: @unchecked Sendable {

	/// The name and version of an installed app, read from disk.
	typealias InstalledInfo = (name: String, version: Version)

	/// Reads the installed app at the given URL. Returns `nil` if it cannot be read.
	typealias InstalledInfoReader = (URL) -> InstalledInfo?

	/// The most entries kept. Older ones are dropped.
	static let maximumEntryCount = 500

	/// The log of the running app. Tests get a log in a temporary directory so they never touch the real one.
	static let shared: UpdateLog = {
		let directory: URL
		if NSClassFromString("XCTestCase") != nil {
			directory = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateLogTests-\(UUID().uuidString)", isDirectory: true)
		} else {
			let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
			directory = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.tnalbant.Tidemark", isDirectory: true)
		}
		return UpdateLog(fileURL: directory.appendingPathComponent("UpdateLog.json"))
	}()

	let fileURL: URL

	private let lock = NSLock()
	private var storage: [UpdateLogEntry]?

	init(fileURL: URL) {
		self.fileURL = fileURL
	}


	// MARK: - Access

	/// All entries, newest first.
	var entries: [UpdateLogEntry] {
		self.lock.lock()
		defer { self.lock.unlock() }
		return self.loaded()
	}

	/// The entries of one app, newest first.
	func entries(forBundleIdentifier bundleIdentifier: String) -> [UpdateLogEntry] {
		self.entries.filter { $0.bundleIdentifier == bundleIdentifier }
	}

	/// Adds an entry as the newest one.
	func append(_ entry: UpdateLogEntry) {
		self.lock.lock()
		var entries = self.loaded()
		entries.insert(entry, at: 0)
		if entries.count > Self.maximumEntryCount {
			entries.removeLast(entries.count - Self.maximumEntryCount)
		}
		self.storage = entries
		self.save(entries)
		self.lock.unlock()
		Self.announceChange()
	}

	/// Records an update that was not installed because of its signature.
	func recordBlocked(appURL: URL, appName: String, bundleIdentifier: String, fromVersion: String, toVersion: String, method: UpdateLogEntry.Method, isAutomatic: Bool = false) {
		self.recordNotInstalled(.blocked, appURL: appURL, appName: appName, bundleIdentifier: bundleIdentifier, fromVersion: fromVersion, toVersion: toVersion, method: method, isAutomatic: isAutomatic)
	}

	/// Records an update that was not installed, with the reason as the outcome.
	func recordNotInstalled(_ outcome: UpdateLogEntry.Outcome, appURL: URL, appName: String, bundleIdentifier: String, fromVersion: String, toVersion: String, method: UpdateLogEntry.Method, isAutomatic: Bool) {
		self.append(UpdateLogEntry(
			id: UUID(), date: Date(), appName: appName, bundleIdentifier: bundleIdentifier, appPath: appURL.path,
			fromVersion: fromVersion, toVersion: toVersion, method: method, outcome: outcome, isAutomatic: isAutomatic ? true : nil
		))
	}

	/// Removes all entries.
	func clear() {
		self.lock.lock()
		self.storage = []
		self.save([])
		self.lock.unlock()
		Self.announceChange()
	}


	// MARK: - Recording

	/// The text shown for a version.
	static func versionString(_ version: Version) -> String {
		for candidate in [version.versionNumber, version.buildNumber] {
			if let candidate, !candidate.isEmpty { return candidate }
		}
		return "?"
	}

	/// The texts shown for an update. When only the build number changed, it is added in brackets, e.g. "1.3 (100)".
	static func versionStrings(from old: Version, to new: Version) -> (from: String, to: String) {
		var from = self.versionString(old), to = self.versionString(new)
		if from == to, let oldBuild = old.buildNumber, let newBuild = new.buildNumber, oldBuild != newBuild, from != oldBuild {
			from += " (\(oldBuild))"
			to += " (\(newBuild))"
		}
		return (from, to)
	}

	/// Whether the version on disk changed. Compares the raw strings: `Version` equality treats e.g. "1.0" and "1.0.0" as the same.
	static func didChange(from old: Version, to new: Version) -> Bool {
		return old.versionNumber != new.versionNumber || old.buildNumber != new.buildNumber
	}

	/// Reads the version of the app at the given URL straight from its Info.plist, bypassing bundle caches, and its name in the Finder.
	static func readInstalledInfo(at url: URL) -> InstalledInfo? {
		let plist = url.appendingPathComponent("Contents/Info.plist")
		guard let data = try? Data(contentsOf: plist),
			  let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return nil }
		let version = Version(versionNumber: info["CFBundleShortVersionString"] as? String, buildNumber: info["CFBundleVersion"] as? String)
		guard !version.isEmpty else { return nil }
		return (App.Bundle.finderName(at: url), version)
	}

	/// Records an update if the app on disk now has a different version than before the update.
	///
	/// The installer may still be replacing the app when the update operation finishes, and Homebrew may have
	/// upgraded nothing. An unchanged version is therefore checked again after each of the given delays. If it
	/// never changes, nothing is recorded.
	/// - parameter completion: Called once the check is settled, with whether an entry was added.
	func recordIfInstalled(
		appURL: URL, bundleIdentifier: String, method: UpdateLogEntry.Method, before: InstalledInfo, backupID: UUID? = nil, isAutomatic: Bool = false,
		reader: @escaping InstalledInfoReader = UpdateLog.readInstalledInfo(at:),
		retryDelays: [TimeInterval] = [5, 30],
		queue: DispatchQueue = .global(qos: .utility),
		completion: ((Bool) -> Void)? = nil
	) {
		func attempt(_ remaining: ArraySlice<TimeInterval>) {
			if let now = reader(appURL), Self.didChange(from: before.version, to: now.version) {
				let versions = Self.versionStrings(from: before.version, to: now.version)
				self.append(UpdateLogEntry(
					id: UUID(), date: Date(), appName: now.name, bundleIdentifier: bundleIdentifier, appPath: appURL.path,
					fromVersion: versions.from, toVersion: versions.to, method: method, backupID: backupID, isAutomatic: isAutomatic ? true : nil
				))
				completion?(true)
				return
			}
			guard let delay = remaining.first else {
				Logger.update.notice("\(bundleIdentifier, privacy: .public) kept its version after the update, so nothing was logged")
				completion?(false)
				return
			}
			queue.asyncAfter(deadline: .now() + delay) { attempt(remaining.dropFirst()) }
		}
		attempt(retryDelays[...])
	}


	// MARK: - Persistence

	private func loaded() -> [UpdateLogEntry] {
		if let storage { return storage }
		let entries = self.read()
		self.storage = entries
		return entries
	}

	private func read() -> [UpdateLogEntry] {
		guard let data = try? Data(contentsOf: self.fileURL) else { return [] }
		do {
			let decoder = JSONDecoder()
			decoder.dateDecodingStrategy = .iso8601
			return Array(try decoder.decode([UpdateLogEntry].self, from: data).prefix(Self.maximumEntryCount))
		} catch {
			Logger.update.notice("The update log could not be read and was set aside: \(error.localizedDescription, privacy: .public)")
			let backup = self.fileURL.appendingPathExtension("corrupt")
			try? FileManager.default.removeItem(at: backup)
			try? FileManager.default.moveItem(at: self.fileURL, to: backup)
			return []
		}
	}

	private func save(_ entries: [UpdateLogEntry]) {
		do {
			try FileManager.default.createDirectory(at: self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			let encoder = JSONEncoder()
			encoder.dateEncodingStrategy = .iso8601
			try encoder.encode(entries).write(to: self.fileURL, options: .atomic)
		} catch {
			Logger.update.error("The update log could not be saved: \(error.localizedDescription, privacy: .public)")
		}
	}

	private static func announceChange() {
		DispatchQueue.main.async { NotificationCenter.default.post(name: .updateLogDidChange, object: nil) }
	}

}
