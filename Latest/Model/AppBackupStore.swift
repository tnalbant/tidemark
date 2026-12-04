//
//  AppBackupStore.swift
//  Latest
//

import Foundation
import Darwin
import os

/// A copy of an app, made right before Tidemark updated it.
struct AppBackup: Codable, Equatable, Identifiable {
	let id: UUID
	let bundleIdentifier: String
	let appName: String
	/// The original file path of the app. Only stored locally.
	let appPath: String
	let versionNumber: String?
	let buildNumber: String?
	let date: Date
	/// The logical size of the copied app in bytes.
	let byteSize: Int64

	/// The version of the backed up app.
	var version: Version { Version(versionNumber: self.versionNumber, buildNumber: self.buildNumber) }
}

extension Notification.Name {

	/// Posted on the main queue after backups were added or removed.
	static let appBackupsDidChange = Notification.Name("LatestAppBackupsDidChange")

}

/// Why a backup could not be restored.
enum AppBackupError: LocalizedError {
	case missingBackup
	case invalidLocation
	case appIsRunning
	case differentAppAtLocation
	case restoreFailed(Error)

	var errorDescription: String? {
		switch self {
		case .missingBackup:
			NSLocalizedString("AppBackupErrorMissing", value: "The backup no longer exists.", comment: "Error when the backup of an app was removed.")
		case .invalidLocation:
			NSLocalizedString("AppBackupErrorInvalidLocation", value: "The app's location is not valid.", comment: "Error when the stored location of an app cannot be used.")
		case .appIsRunning:
			NSLocalizedString("AppBackupErrorRunning", value: "The app is still open.", comment: "Error when an app must be quit before its earlier version is restored.")
		case .differentAppAtLocation:
			NSLocalizedString("AppBackupErrorDifferentApp", value: "Another app is now at this location, so nothing was changed.", comment: "Error when another app replaced the app that should be restored.")
		case .restoreFailed(let underlying):
			String(format: NSLocalizedString("AppBackupErrorFailed", value: "The app could not be moved back: %@", comment: "Error when restoring an earlier version failed. The parameter is the underlying reason."), underlying.localizedDescription)
		}
	}
}

/// Keeps one backup per app, made before Tidemark installs an update, so the update can be undone.
///
/// All methods are synchronous and thread safe. Call them from a background thread: copying and moving apps takes time.
final class AppBackupStore: @unchecked Sendable {

	/// The result of a restore.
	struct RestoreResult {
		/// The app that is installed now.
		let restored: UpdateLog.InstalledInfo
		/// The version that was installed before, if there was one.
		let replacedVersion: Version?
	}

	/// A backup that is copied but not yet part of the store.
	struct PendingBackup: Equatable {
		let backup: AppBackup
		fileprivate let stagingURL: URL

		var id: UUID { self.backup.id }
	}

	/// The most space all backups together may take (logical bytes).
	static let maximumTotalSize: Int64 = 10 * 1024 * 1024 * 1024
	/// How long a backup is kept.
	static let maximumAge: TimeInterval = 30 * 24 * 60 * 60
	/// Free space that must stay free on the volume after a backup.
	static let requiredFreeSpaceMargin: Int64 = 2 * 1024 * 1024 * 1024
	/// How long an unfinished staging folder is kept.
	static let maximumStagingAge: TimeInterval = 24 * 60 * 60

	/// The store of the running app. Tests get a store in a temporary directory so they never touch the real one.
	static let shared: AppBackupStore = {
		let directory: URL
		if NSClassFromString("XCTestCase") != nil {
			directory = FileManager.default.temporaryDirectory.appendingPathComponent("AppBackupTests-\(UUID().uuidString)", isDirectory: true)
		} else {
			let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
			directory = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.tnalbant.Tidemark", isDirectory: true).appendingPathComponent("Backups", isDirectory: true)
		}
		return AppBackupStore(rootURL: directory)
	}()

	private static let metadataName = "Backup.json"
	private static let stagingPrefix = ".staging-"

	let rootURL: URL
	let maximumTotalSize: Int64
	let maximumAge: TimeInterval
	let requiredFreeSpaceMargin: Int64
	private let now: () -> Date
	private let lock = NSLock()
	/// Staging folders that are being written right now. Pruning never removes them.
	private var activeStaging = Set<String>()

	init(rootURL: URL, maximumTotalSize: Int64 = AppBackupStore.maximumTotalSize, maximumAge: TimeInterval = AppBackupStore.maximumAge,
		 requiredFreeSpaceMargin: Int64 = AppBackupStore.requiredFreeSpaceMargin, now: @escaping () -> Date = Date.init) {
		self.rootURL = rootURL
		self.maximumTotalSize = maximumTotalSize
		self.maximumAge = maximumAge
		self.requiredFreeSpaceMargin = requiredFreeSpaceMargin
		self.now = now
	}


	// MARK: - Creating backups

	/// Copies the app into a staging folder. Returns `nil` if the app cannot or should not be backed up.
	///
	/// Pass the result to `commit(_:)` once the update is installed, or to `discard(_:)`.
	///
	/// The copy runs without holding the store's lock, so the store stays usable while a big app is copied.
	func prepareBackup(of appURL: URL, bundleIdentifier: String) -> PendingBackup? {
		guard let info = UpdateLog.readInstalledInfo(at: appURL) else { return nil }
		let size = Self.size(of: appURL)
		guard size <= self.maximumTotalSize else {
			Logger.update.notice("\(bundleIdentifier, privacy: .public) is too large to back up")
			return nil
		}

		let fileManager = FileManager.default
		do {
			try fileManager.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
		} catch {
			Logger.update.error("The backup folder could not be created: \(error.localizedDescription, privacy: .public)")
			return nil
		}
		if let free = try? self.rootURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
		   free < size + self.requiredFreeSpaceMargin {
			Logger.update.notice("There is not enough free space to back up \(bundleIdentifier, privacy: .public)")
			return nil
		}

		let id = UUID()
		let staging = self.rootURL.appendingPathComponent(Self.stagingPrefix + id.uuidString, isDirectory: true)
		self.lock.lock()
		self.activeStaging.insert(staging.lastPathComponent)
		self.lock.unlock()
		defer {
			self.lock.lock()
			self.activeStaging.remove(staging.lastPathComponent)
			self.lock.unlock()
		}
		do {
			try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
			let destination = staging.appendingPathComponent(appURL.lastPathComponent, isDirectory: true)
			try Self.copy(appURL, to: destination)
			let backup = AppBackup(
				id: id, bundleIdentifier: bundleIdentifier, appName: info.name, appPath: appURL.path,
				versionNumber: info.version.versionNumber, buildNumber: info.version.buildNumber, date: self.now(), byteSize: size
			)
			try Self.encoder.encode(backup).write(to: staging.appendingPathComponent(Self.metadataName), options: .atomic)
			return PendingBackup(backup: backup, stagingURL: staging)
		} catch {
			Logger.update.error("\(bundleIdentifier, privacy: .public) could not be backed up: \(error.localizedDescription, privacy: .public)")
			try? fileManager.removeItem(at: staging)
			return nil
		}
	}

	/// Makes the pending backup the backup of its app and removes older backups of that app.
	func commit(_ pending: PendingBackup) {
		self.lock.lock()
		let destination = self.directory(for: pending.id)
		do {
			try FileManager.default.moveItem(at: pending.stagingURL, to: destination)
			for other in self.listedBackups() where other.bundleIdentifier == pending.backup.bundleIdentifier && other.id != pending.id {
				try? FileManager.default.removeItem(at: self.directory(for: other.id))
			}
			self.pruneLocked(now: self.now(), removeAllStaging: false)
		} catch {
			Logger.update.error("A backup could not be saved: \(error.localizedDescription, privacy: .public)")
			try? FileManager.default.removeItem(at: pending.stagingURL)
		}
		self.lock.unlock()
		Self.announceChange()
	}

	/// Deletes a pending backup.
	func discard(_ pending: PendingBackup) {
		self.lock.lock()
		try? FileManager.default.removeItem(at: pending.stagingURL)
		self.lock.unlock()
	}


	// MARK: - Access

	/// The backup with the given identifier, if it is complete.
	func backup(id: UUID) -> AppBackup? {
		self.lock.lock()
		defer { self.lock.unlock() }
		return self.readBackup(in: self.directory(for: id))
	}

	/// The backup of the app with the given bundle identifier.
	func backup(forBundleIdentifier bundleIdentifier: String) -> AppBackup? {
		self.allBackups().first { $0.bundleIdentifier == bundleIdentifier }
	}

	/// All complete backups, newest first.
	func allBackups() -> [AppBackup] {
		self.lock.lock()
		defer { self.lock.unlock() }
		return self.listedBackups()
	}


	// MARK: - Pruning

	/// Removes stale staging folders, broken and old backups, and then the oldest backups until all fit the size limit.
	/// Only touches items inside the backup folder.
	func prune(now: Date = Date(), removeAllStaging: Bool = false) {
		self.lock.lock()
		self.pruneLocked(now: now, removeAllStaging: removeAllStaging)
		self.lock.unlock()
		Self.announceChange()
	}

	private func pruneLocked(now: Date, removeAllStaging: Bool) {
		let fileManager = FileManager.default
		let urls = (try? fileManager.contentsOfDirectory(at: self.rootURL, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [])) ?? []

		var backups = [AppBackup]()
		for url in urls {
			let name = url.lastPathComponent
			if name.hasPrefix(Self.stagingPrefix) {
				guard !self.activeStaging.contains(name) else { continue }
				let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
				if removeAllStaging || now.timeIntervalSince(modified) > Self.maximumStagingAge {
					try? fileManager.removeItem(at: url)
				}
			} else if UUID(uuidString: name) != nil {
				if let backup = self.readBackup(in: url), now.timeIntervalSince(backup.date) <= self.maximumAge {
					backups.append(backup)
				} else {
					try? fileManager.removeItem(at: url)
				}
			}
		}

		backups.sort { $0.date > $1.date }
		var total = backups.reduce(Int64(0)) { $0 + $1.byteSize }
		while total > self.maximumTotalSize, let oldest = backups.popLast() {
			try? fileManager.removeItem(at: self.directory(for: oldest.id))
			total -= oldest.byteSize
		}
	}


	// MARK: - Restoring

	/// Puts a backed up app back at its original location. The app that is installed there moves to the Trash.
	///
	/// - parameter isRunning: Whether the app at the given location is running.
	/// - parameter trash: Moves an item to the Trash and returns where it ended up.
	/// - parameter move: Moves the backed up app to its place.
	func restore(
		id: UUID,
		isRunning: (URL) -> Bool,
		trash: (URL) throws -> URL = { url in
			var resulting: NSURL?
			try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
			return (resulting as URL?) ?? url
		},
		move: (URL, URL) throws -> Void = AppBackupStore.moveApp(from:to:)
	) throws -> RestoreResult {
		self.lock.lock()
		defer { self.lock.unlock() }

		let fileManager = FileManager.default
		let directory = self.directory(for: id)
		guard let backup = self.readBackup(in: directory), let source = self.appURL(in: directory) else { throw AppBackupError.missingBackup }
		guard Self.bundleIdentifier(at: source) == backup.bundleIdentifier else { throw AppBackupError.missingBackup }

		let path = backup.appPath
		let components = (path as NSString).pathComponents
		guard path.hasPrefix("/"), path.hasSuffix(".app"), !components.contains(".."), !components.contains(".") else { throw AppBackupError.invalidLocation }
		let target = URL(fileURLWithPath: path, isDirectory: true)

		guard !isRunning(target) else { throw AppBackupError.appIsRunning }

		var trashed: URL?
		var replacedVersion: Version?
		if fileManager.fileExists(atPath: target.path) {
			guard Self.bundleIdentifier(at: target) == backup.bundleIdentifier else { throw AppBackupError.differentAppAtLocation }
			replacedVersion = UpdateLog.readInstalledInfo(at: target)?.version
			do {
				trashed = try trash(target)
			} catch {
				throw AppBackupError.restoreFailed(error)
			}
		}

		do {
			try move(source, target)
		} catch {
			if let trashed {
				try? fileManager.removeItem(at: target)
				try? fileManager.moveItem(at: trashed, to: target)
			}
			throw AppBackupError.restoreFailed(error)
		}

		try? fileManager.removeItem(at: directory)
		Self.announceChange()
		let restored = UpdateLog.readInstalledInfo(at: target) ?? (backup.appName, backup.version)
		return RestoreResult(restored: restored, replacedVersion: replacedVersion)
	}

	/// Moves an app. Falls back to copying when the destination is on another volume.
	static func moveApp(from source: URL, to destination: URL) throws {
		do {
			try FileManager.default.moveItem(at: source, to: destination)
		} catch {
			let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
			guard (error as NSError).code == NSFileWriteVolumeReadOnlyError || underlying?.code == Int(EXDEV) || (error as NSError).code == Int(EXDEV) else { throw error }
			try self.copy(source, to: destination)
			try FileManager.default.removeItem(at: source)
		}
	}


	// MARK: - Helpers

	private static let encoder: JSONEncoder = {
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		return encoder
	}()

	private static let decoder: JSONDecoder = {
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		return decoder
	}()

	private func directory(for id: UUID) -> URL {
		self.rootURL.appendingPathComponent(id.uuidString, isDirectory: true)
	}

	/// The app inside a backup folder.
	private func appURL(in directory: URL) -> URL? {
		let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
		return items.first { $0.pathExtension == "app" }
	}

	/// Reads a complete backup: readable metadata and an app next to it.
	private func readBackup(in directory: URL) -> AppBackup? {
		guard let data = try? Data(contentsOf: directory.appendingPathComponent(Self.metadataName)),
			  let backup = try? Self.decoder.decode(AppBackup.self, from: data),
			  directory.lastPathComponent == backup.id.uuidString,
			  self.appURL(in: directory) != nil else { return nil }
		return backup
	}

	private func listedBackups() -> [AppBackup] {
		let urls = (try? FileManager.default.contentsOfDirectory(at: self.rootURL, includingPropertiesForKeys: nil)) ?? []
		return urls
			.filter { UUID(uuidString: $0.lastPathComponent) != nil }
			.compactMap { self.readBackup(in: $0) }
			.sorted { $0.date > $1.date }
	}

	private static func bundleIdentifier(at url: URL) -> String? {
		guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
			  let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return nil }
		return info["CFBundleIdentifier"] as? String
	}

	/// The logical size of everything inside the folder. Symbolic links are not followed.
	static func size(of url: URL) -> Int64 {
		let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]
		guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: []) else { return 0 }
		var total: Int64 = 0
		for case let file as URL in enumerator {
			guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
			total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
		}
		return total
	}

	/// Copies an app with clone support, keeping symbolic links, permissions and extended attributes.
	private static func copy(_ source: URL, to destination: URL) throws {
		let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE | COPYFILE_NOFOLLOW)
		let result = copyfile(source.path, destination.path, nil, flags)
		guard result == 0 else {
			throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
		}
	}

	private static func announceChange() {
		DispatchQueue.main.async { NotificationCenter.default.post(name: .appBackupsDidChange, object: nil) }
	}

}
