//
//  AutoInstall.swift
//  Latest
//

import AppKit
import os

private let AutoInstallBundleIdentifiersKey = "AutoInstallBundleIdentifiersKey"
private let AutoInstallAttemptsKey = "AutoInstallAttemptsKey"

extension Notification.Name {

	/// Posted on the main queue after automatic installs were switched on or off for an app.
	static let autoInstallSettingsDidChange = Notification.Name("LatestAutoInstallSettingsDidChange")

}

/// Stores which apps are updated automatically, and which version was already tried.
///
/// Automatic installs are off for every app until the user switches them on. An update is tried
/// automatically at most once per remote version, so a block or failure is not repeated after every check.
enum AutoInstallSettings {

	/// Serializes read-modify-write cycles.
	private static let lock = NSLock()

	/// The defaults the settings are stored in. Tests replace it with a throwaway suite.
	nonisolated(unsafe) static var defaults: UserDefaults = .standard

	/// Identifies the remote version an automatic install was tried for.
	static func versionKey(for version: Version?) -> String {
		"\(version?.versionNumber ?? "")|\(version?.buildNumber ?? "")"
	}

	/// The bundle identifiers that are updated automatically.
	static var enabledBundleIdentifiers: [String] {
		lock.lock()
		defer { lock.unlock() }
		return defaults.stringArray(forKey: AutoInstallBundleIdentifiersKey) ?? []
	}

	/// The number of apps that are updated automatically.
	static var enabledCount: Int { enabledBundleIdentifiers.count }

	static func isEnabled(for bundleIdentifier: String) -> Bool {
		enabledBundleIdentifiers.contains(bundleIdentifier)
	}

	/// Switches automatic installs on or off for the app. Switching off forgets the version that was tried.
	static func setEnabled(_ enabled: Bool, for bundleIdentifier: String) {
		lock.lock()
		var identifiers = defaults.stringArray(forKey: AutoInstallBundleIdentifiersKey) ?? []
		let isEnabled = identifiers.contains(bundleIdentifier)
		guard isEnabled != enabled else {
			lock.unlock()
			return
		}
		if enabled {
			identifiers.append(bundleIdentifier)
		} else {
			identifiers.removeAll { $0 == bundleIdentifier }
			var attempts = defaults.dictionary(forKey: AutoInstallAttemptsKey) as? [String: String] ?? [:]
			if attempts.removeValue(forKey: bundleIdentifier) != nil {
				defaults.set(attempts, forKey: AutoInstallAttemptsKey)
			}
		}
		defaults.set(identifiers, forKey: AutoInstallBundleIdentifiersKey)
		lock.unlock()
		announceChange()
	}

	/// Whether an automatic install was already tried for this version of the app.
	static func hasAttempted(_ bundleIdentifier: String, versionKey: String) -> Bool {
		lock.lock()
		defer { lock.unlock() }
		let attempts = defaults.dictionary(forKey: AutoInstallAttemptsKey) as? [String: String]
		return attempts?[bundleIdentifier] == versionKey
	}

	/// Remembers that an automatic install was tried for this version of the app.
	static func recordAttempt(_ bundleIdentifier: String, versionKey: String) {
		lock.lock()
		defer { lock.unlock() }
		var attempts = defaults.dictionary(forKey: AutoInstallAttemptsKey) as? [String: String] ?? [:]
		attempts[bundleIdentifier] = versionKey
		defaults.set(attempts, forKey: AutoInstallAttemptsKey)
	}

	private static func announceChange() {
		if Thread.isMainThread {
			NotificationCenter.default.post(name: .autoInstallSettingsDidChange, object: nil)
		} else {
			DispatchQueue.main.async { NotificationCenter.default.post(name: .autoInstallSettingsDidChange, object: nil) }
		}
	}

}

/// Installs updates by itself for the apps the user chose, when it is safe to do so.
///
/// It only starts an update when the app is not running and it is not quiet time. Whether the developer matches
/// and a backup exists is decided by the update operation itself, which then logs the outcome.
@MainActor
final class AutoInstaller {

	static let shared = AutoInstaller()

	/// Seconds added after the quiet hours end, so the timer never fires just before them.
	static let quietEndMargin: TimeInterval = 5

	/// Whether an update is started automatically. Every blocker alone is enough to say no.
	nonisolated static func shouldAutoInstall(isEnabled: Bool, isPendingUpdate: Bool, isEligibleSource: Bool, isRunning: Bool, isUpdating: Bool, alreadyAttempted: Bool, inQuietHours: Bool) -> Bool {
		isEnabled && isPendingUpdate && isEligibleSource && !isRunning && !isUpdating && !alreadyAttempted && !inQuietHours
	}

	/// Whether Tidemark installs the update itself: Sparkle, or a cask Homebrew manages. Never the App Store or "open the app" actions.
	nonisolated static func isEligibleSource(_ app: App) -> Bool {
		switch app.source {
		case .sparkle: app.usesBuiltInUpdater
		case .homebrew: app.usesBuiltInUpdater
		case .none, .appStore, .vendor, .github: false
		}
	}

	/// Whether the app is open.
	nonisolated static func isApplicationRunning(_ app: App) -> Bool {
		let target = app.fileURL.standardizedFileURL
		return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == target }
	}

	// MARK: - Dependencies

	private let apps: () -> [App]
	private let now: () -> Date
	private let calendar: Calendar
	private let quietHours: () -> QuietHours?
	private let isRunning: (App) -> Bool
	private let startUpdate: (App, UpdateOperation.Options) -> Void
	private let makeTimer: (Date, @escaping () -> Void) -> Timer?

	private var timer: Timer?
	private var observers = [(center: NotificationCenter, token: NSObjectProtocol)]()
	private var hasStarted = false

	/// When the quiet timer fires, if it is armed.
	private(set) var quietTimerDate: Date?

	init(
		apps: @escaping () -> [App] = { UpdateCheckCoordinator.shared.appProvider.appsWithUpdates },
		now: @escaping () -> Date = { Date() },
		calendar: Calendar = .current,
		quietHours: @escaping () -> QuietHours? = { AutomationSettings.quietHours },
		isRunning: @escaping (App) -> Bool = AutoInstaller.isApplicationRunning(_:),
		startUpdate: @escaping (App, UpdateOperation.Options) -> Void = { $0.performUpdate(options: $1) },
		makeTimer: @escaping (Date, @escaping () -> Void) -> Timer? = { date, block in
			let timer = Timer(fire: date, interval: 0, repeats: false) { _ in block() }
			RunLoop.main.add(timer, forMode: .common)
			return timer
		}
	) {
		self.apps = apps
		self.now = now
		self.calendar = calendar
		self.quietHours = quietHours
		self.isRunning = isRunning
		self.startUpdate = startUpdate
		self.makeTimer = makeTimer
	}

	/// Starts watching for finished checks, settings changes and wakes from sleep.
	func start() {
		guard !self.hasStarted else { return }
		self.hasStarted = true

		let center = NotificationCenter.default
		for name in [Notification.Name.updateCheckDidFinish, .autoInstallSettingsDidChange, .automationSettingsDidChange] {
			let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?.evaluate() }
			}
			self.observers.append((center, token))
		}
		let workspace = NSWorkspace.shared.notificationCenter
		let woke = workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.evaluate() }
		}
		self.observers.append((workspace, woke))
		self.evaluate()
	}

	/// Starts the automatic installs that are due. Inside the quiet hours nothing starts and a timer is armed for their end.
	func evaluate() {
		let now = self.now()
		if let quiet = self.quietHours(), quiet.contains(now, calendar: self.calendar) {
			self.armTimer(at: quiet.end(after: now, calendar: self.calendar).addingTimeInterval(Self.quietEndMargin))
			return
		}
		self.cancelTimer()

		for app in self.apps() {
			let key = AutoInstallSettings.versionKey(for: app.remoteVersion)
			let bundleIdentifier = app.bundleIdentifier
			guard Self.shouldAutoInstall(
				isEnabled: AutoInstallSettings.isEnabled(for: bundleIdentifier),
				isPendingUpdate: app.isPendingUpdate,
				isEligibleSource: Self.isEligibleSource(app),
				isRunning: self.isRunning(app),
				isUpdating: app.isUpdating,
				alreadyAttempted: AutoInstallSettings.hasAttempted(bundleIdentifier, versionKey: key),
				inQuietHours: false
			) else { continue }

			AutoInstallSettings.recordAttempt(bundleIdentifier, versionKey: key)
			Logger.update.notice("Starting the automatic update of \(bundleIdentifier, privacy: .public)")
			let toVersion = app.remoteVersion.map { UpdateLog.versionString($0) }
			self.startUpdate(app, UpdateOperation.Options(isAutomatic: true, toVersion: toVersion))
		}
	}

	private func armTimer(at date: Date) {
		self.timer?.invalidate()
		self.quietTimerDate = date
		self.timer = self.makeTimer(date) { [weak self] in
			MainActor.assumeIsolated {
				self?.timer = nil
				self?.quietTimerDate = nil
				self?.evaluate()
			}
		}
	}

	private func cancelTimer() {
		self.timer?.invalidate()
		self.timer = nil
		self.quietTimerDate = nil
	}

}
