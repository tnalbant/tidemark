//
//  AutoInstall.swift
//  Latest
//

import AppKit
import os

private let AutoInstallBundleIdentifiersKey = "AutoInstallBundleIdentifiersKey"
private let AutoInstallAttemptsKey = "AutoInstallAttemptsKey"
private let AutoInstallRetriesKey = "AutoInstallRetriesKey"
private let AutoInstallModeKey = "AutoInstallModeKey"
private let AutoInstallExcludedBundleIdentifiersKey = "AutoInstallExcludedBundleIdentifiersKey"

extension Notification.Name {

	/// Posted on the main queue after automatic installs were switched on or off for an app.
	static let autoInstallSettingsDidChange = Notification.Name("LatestAutoInstallSettingsDidChange")

	/// Posted on the main queue after an update that Tidemark started by itself was installed. The object is the app's name.
	static let automaticUpdateDidInstall = Notification.Name("LatestAutomaticUpdateDidInstall")

}

/// Stores which apps are updated automatically, and which version was already tried.
///
/// One setting decides the scope: off, only the apps the user chose, or every eligible app except the ones
/// the user left out. It is off until the user changes it; someone who chose apps before the setting existed
/// keeps them. An update is tried automatically a few times per remote version, with growing pauses, so a lost
/// connection does not cost the update and a real problem is not repeated after every check.
enum AutoInstallSettings {

	/// Which apps are updated automatically.
	enum Mode: String, CaseIterable {
		/// No app.
		case off
		/// Only the apps switched on in their details.
		case chosen
		/// Every eligible app, except the ones switched off in their details.
		case all
	}

	/// Serializes read-modify-write cycles.
	private static let lock = NSLock()

	/// The defaults the settings are stored in. Tests replace it with a throwaway suite.
	nonisolated(unsafe) static var defaults: UserDefaults = .standard

	/// Identifies the remote version an automatic install was tried for.
	static func versionKey(for version: Version?) -> String {
		"\(version?.versionNumber ?? "")|\(version?.buildNumber ?? "")"
	}

	/// The scope of automatic installs. Until it is set, apps chosen earlier keep being updated.
	static var mode: Mode {
		get {
			lock.lock()
			defer { lock.unlock() }
			if let raw = defaults.string(forKey: AutoInstallModeKey), let mode = Mode(rawValue: raw) {
				return mode
			}
			return (defaults.stringArray(forKey: AutoInstallBundleIdentifiersKey) ?? []).isEmpty ? .off : .chosen
		}
		set {
			lock.lock()
			defaults.set(newValue.rawValue, forKey: AutoInstallModeKey)
			lock.unlock()
			announceChange()
		}
	}

	/// The apps chosen in their details. They are remembered while another mode is set.
	static var chosenBundleIdentifiers: [String] {
		lock.lock()
		defer { lock.unlock() }
		return defaults.stringArray(forKey: AutoInstallBundleIdentifiersKey) ?? []
	}

	/// The apps left out while every eligible app is updated.
	static var excludedBundleIdentifiers: [String] {
		lock.lock()
		defer { lock.unlock() }
		return defaults.stringArray(forKey: AutoInstallExcludedBundleIdentifiersKey) ?? []
	}

	/// The number of chosen apps.
	static var chosenCount: Int { chosenBundleIdentifiers.count }

	/// The number of apps left out.
	static var excludedCount: Int { excludedBundleIdentifiers.count }

	static func isEnabled(for bundleIdentifier: String) -> Bool {
		switch mode {
		case .off: false
		case .chosen: chosenBundleIdentifiers.contains(bundleIdentifier)
		case .all: !excludedBundleIdentifiers.contains(bundleIdentifier)
		}
	}

	/// Switches automatic installs on or off for the app: while every app is updated this leaves it out or
	/// takes it back, otherwise it chooses the app or drops it. Switching off forgets the version that was tried.
	static func setEnabled(_ enabled: Bool, for bundleIdentifier: String) {
		let mode = self.mode
		lock.lock()
		let changed: Bool
		if mode == .all {
			changed = update(AutoInstallExcludedBundleIdentifiersKey, contains: !enabled, bundleIdentifier)
		} else {
			changed = update(AutoInstallBundleIdentifiersKey, contains: enabled, bundleIdentifier)
		}
		// Choosing an app before the scope was ever set means choosing apps one by one; storing that keeps
		// the scope from turning off by itself when the last chosen app is dropped.
		if changed && defaults.string(forKey: AutoInstallModeKey) == nil {
			defaults.set(Mode.chosen.rawValue, forKey: AutoInstallModeKey)
		}
		if changed && !enabled {
			var attempts = defaults.dictionary(forKey: AutoInstallAttemptsKey) as? [String: String] ?? [:]
			if attempts.removeValue(forKey: bundleIdentifier) != nil {
				defaults.set(attempts, forKey: AutoInstallAttemptsKey)
			}
			setRetries(nil, for: bundleIdentifier)
		}
		lock.unlock()
		if changed { announceChange() }
	}

	/// Adds the identifier to the stored list or removes it. Returns whether the list changed. Call it inside the lock.
	private static func update(_ key: String, contains: Bool, _ bundleIdentifier: String) -> Bool {
		var identifiers = defaults.stringArray(forKey: key) ?? []
		guard identifiers.contains(bundleIdentifier) != contains else { return false }
		if contains {
			identifiers.append(bundleIdentifier)
		} else {
			identifiers.removeAll { $0 == bundleIdentifier }
		}
		defaults.set(identifiers, forKey: key)
		return true
	}

	/// Whether an automatic install was already tried for this version of the app.
	static func hasAttempted(_ bundleIdentifier: String, versionKey: String) -> Bool {
		lock.lock()
		defer { lock.unlock() }
		let attempts = defaults.dictionary(forKey: AutoInstallAttemptsKey) as? [String: String]
		return attempts?[bundleIdentifier] == versionKey
	}

	/// The most times one version of an app is tried.
	static let maximumAttempts = 3

	/// The pause after the first failed attempt. It grows with every further one.
	static let retryPause: TimeInterval = 60 * 60

	/// Whether an automatic install may be tried now: this version is new, or an earlier attempt failed some time ago.
	static func mayAttempt(_ bundleIdentifier: String, versionKey: String, now: Date = Date()) -> Bool {
		guard hasAttempted(bundleIdentifier, versionKey: versionKey) else { return true }
		lock.lock()
		defer { lock.unlock() }
		// Versions tried before there were retries, and versions that were blocked, have no entry and stay as they are.
		guard let retries = (defaults.dictionary(forKey: AutoInstallRetriesKey) as? [String: [Double]])?[bundleIdentifier], retries.count == 2 else { return false }
		let count = retries[0], last = Date(timeIntervalSinceReferenceDate: retries[1])
		return Int(count) < maximumAttempts && now.timeIntervalSince(last) >= retryPause * count
	}

	/// Remembers that an automatic install was tried for this version of the app.
	static func recordAttempt(_ bundleIdentifier: String, versionKey: String, now: Date = Date()) {
		lock.lock()
		defer { lock.unlock() }
		var attempts = defaults.dictionary(forKey: AutoInstallAttemptsKey) as? [String: String] ?? [:]
		let earlier = attempts[bundleIdentifier] == versionKey ? (defaults.dictionary(forKey: AutoInstallRetriesKey) as? [String: [Double]])?[bundleIdentifier]?.first ?? 0 : 0
		attempts[bundleIdentifier] = versionKey
		defaults.set(attempts, forKey: AutoInstallAttemptsKey)
		setRetries([earlier + 1, now.timeIntervalSinceReferenceDate], for: bundleIdentifier)
	}

	/// Keeps the version that was tried last from being tried again, because the result would be the same.
	static func giveUp(on bundleIdentifier: String) {
		lock.lock()
		defer { lock.unlock() }
		setRetries(nil, for: bundleIdentifier)
	}

	/// Stores how often and when the app was tried. Call it inside the lock.
	private static func setRetries(_ value: [Double]?, for bundleIdentifier: String) {
		var retries = defaults.dictionary(forKey: AutoInstallRetriesKey) as? [String: [Double]] ?? [:]
		guard retries[bundleIdentifier] != value else { return }
		retries[bundleIdentifier] = value
		defaults.set(retries, forKey: AutoInstallRetriesKey)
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

	/// Seconds between an app quitting and its automatic update.
	private static let quitMargin: TimeInterval = 10

	/// Whether an update is started automatically. Every blocker alone is enough to say no.
	nonisolated static func shouldAutoInstall(isEnabled: Bool, isPendingUpdate: Bool, isEligibleSource: Bool, isRunning: Bool, isUpdating: Bool, alreadyAttempted: Bool, inQuietHours: Bool) -> Bool {
		isEnabled && isPendingUpdate && isEligibleSource && !isRunning && !isUpdating && !alreadyAttempted && !inQuietHours
	}

	/// Whether Tidemark installs the update itself: Sparkle, a cask Homebrew manages, or a GitHub release asset that clearly fits. Never the App Store or "open the app" actions.
	nonisolated static func isEligibleSource(_ app: App) -> Bool {
		switch app.source {
		case .sparkle: app.usesBuiltInUpdater
		case .homebrew: app.usesBuiltInUpdater
		case .github: app.usesBuiltInUpdater
		case .none, .appStore, .vendor: false
		}
	}

	/// Whether the process is a test host. The first window opens before the test framework is loaded, so the environment counts as well.
	nonisolated static var isRunningTests: Bool {
		NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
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
		// The test host runs the whole app. Its shared installer must never act on this Mac's real apps
		// when a test changes the settings, so it stays idle there; tests drive their own instances.
		guard !(self === Self.shared && Self.isRunningTests) else { return }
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
		// An app that was left alone because it was open can be updated once the user quits it.
		let quit = workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { _ in
			guard AutoInstallSettings.mode != .off else { return }
			// Apps that restart themselves are back by then, and what they do while quitting is done.
			DispatchQueue.main.asyncAfter(deadline: .now() + Self.quitMargin) { [weak self] in self?.evaluate() }
		}
		self.observers.append((workspace, quit))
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
				alreadyAttempted: !AutoInstallSettings.mayAttempt(bundleIdentifier, versionKey: key, now: now),
				inQuietHours: false
			) else { continue }

			AutoInstallSettings.recordAttempt(bundleIdentifier, versionKey: key, now: now)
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
