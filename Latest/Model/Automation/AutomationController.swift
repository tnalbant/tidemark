//
//  AutomationController.swift
//  Latest
//

import AppKit
import UserNotifications

/// Runs update checks on a schedule while Latest is running.
final class UpdateScheduler {

	private var timer: Timer?
	private var isAutomaticCheckRunning = false
	private var observers = [NSObjectProtocol]()
	private var hasStarted = false

	/// Starts observing the app and schedules the first check.
	func start() {
		guard !hasStarted else { return }
		hasStarted = true

		let center = NotificationCenter.default
		observers.append(center.addObserver(forName: .updateCheckDidFinish, object: nil, queue: .main) { [weak self] _ in
			self?.didFinishCheck()
		})
		observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
			self?.checkIfDue()
		})

		reschedule()

		// Give the window's initial check a moment to start, so a launch does not check twice.
		if AutomationSettings.isCheckDue {
			DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
				self?.checkIfDue()
			}
		}
	}

	/// Stops the timer. Used when automatic checks are turned off.
	func stop() {
		timer?.invalidate()
		timer = nil
	}

	/// Recomputes the next check date, e.g. after the interval changed.
	func reschedule() {
		stop()
		guard AutomationSettings.automaticallyChecksForUpdates else { return }

		let lastCheck = AutomationSettings.lastCheckDate ?? .distantPast
		let nextCheck = lastCheck.addingTimeInterval(AutomationSettings.checkInterval)
		var delay = max(30, nextCheck.timeIntervalSinceNow)
		// After failed scans, wait longer each time instead of retrying every 30 seconds.
		if let notBefore = AutomationSettings.retryNotBefore {
			delay = max(delay, notBefore.timeIntervalSinceNow)
		}

		let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
			self?.runAutomaticCheck()
		}
		RunLoop.main.add(timer, forMode: .common)
		self.timer = timer
	}

	private func runAutomaticCheck() {
		guard AutomationSettings.automaticallyChecksForUpdates else { return }
		guard !UpdateCheckCoordinator.shared.isChecking else {
			reschedule()
			return
		}

		isAutomaticCheckRunning = true
		if !UpdateCheckCoordinator.shared.run() {
			isAutomaticCheckRunning = false
		}
	}

	private func checkIfDue() {
		guard AutomationSettings.isCheckDue else { return }
		runAutomaticCheck()
	}

	private func didFinishCheck() {
		isAutomaticCheckRunning = false
		// Whoever started the check: nothing is sent while the user looks at the list, or about updates already announced.
		UpdateNotifier.shared.notifyIfNeeded()
		// A summary missed while the Mac was off is caught up after the next finished check.
		UpdateNotifier.shared.deliverWeeklySummaryIfDue()

		reschedule()
	}

}

/// Shows a notification when a background check finds new updates, and a weekly summary.
final class UpdateNotifier: NSObject, UNUserNotificationCenterDelegate {

	/// What to do with a notification that is about to be shown.
	enum Decision: Equatable {
		case post
		case deferUntil(Date)
		case skip
	}

	static let shared = UpdateNotifier()

	/// Seconds added after the quiet hours end, so the timer never fires just before them.
	private static let quietEndMargin: TimeInterval = 5

	private var hasStarted = false
	private var notificationPending = false
	private var summaryPending = false
	private var observers = [NSObjectProtocol]()

	/// Whether the update notification waits for the quiet hours to end.
	private var notificationDeferred = false

	/// Whether the weekly summary waits for the quiet hours to end.
	private var summaryDeferred = false

	/// One timer for everything deferred by the quiet hours.
	private var quietTimer: Timer?
	private var summaryTimer: Timer?

	/// Installs the notification delegate and starts watching for wake and settings changes.
	func start() {
		guard !hasStarted else { return }
		hasStarted = true
		UNUserNotificationCenter.current().delegate = self

		observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
			self?.reevaluate()
		})
		observers.append(NotificationCenter.default.addObserver(forName: .automationSettingsDidChange, object: nil, queue: .main) { [weak self] _ in
			self?.reevaluate()
		})
		observers.append(NotificationCenter.default.addObserver(forName: .automaticUpdateDidInstall, object: nil, queue: .main) { [weak self] notification in
			guard let name = notification.object as? String else { return }
			self?.automaticUpdateDidInstall(name)
		})
		reevaluate()
	}

	/// The apps updated automatically since the last notification about it.
	private var installedNames = [String]()

	/// Tells the user what was updated automatically, once for all updates of a round.
	private func automaticUpdateDidInstall(_ name: String) {
		installedNames.append(name)
		guard installedNames.count == 1 else { return }
		MainActor.assumeIsolated {
			SelfUpdater.whenIdle(isBusy: { UpdateQueue.shared.operationCount > 0 }, interval: 3) { [weak self] in
				guard let self else { return }
				let names = self.installedNames
				self.installedNames = []
				guard AutomationSettings.notifyAboutUpdates, !self.isMainWindowInUse else { return }
				let content = UNMutableNotificationContent()
				content.title = Self.installedTitle(count: names.count)
				content.body = Self.nameList(for: names)
				self.add(UNNotificationRequest(identifier: "TidemarkAutomaticallyInstalled", content: content, trigger: nil)) { _ in }
			}
		}
	}

	static func installedTitle(count: Int) -> String {
		count == 1
			? NSLocalizedString("OneAppUpdatedNotification", value: "1 app was updated", comment: "Title of the notification sent after one app was updated automatically.")
			: String(format: NSLocalizedString("AppsUpdatedNotification", value: "%d apps were updated", comment: "Title of the notification sent after several apps were updated automatically. The placeholder is the number of apps."), count)
	}

	/// Asks for permission the first time notifications are enabled.
	func requestAuthorizationIfNeeded() {
		// New users first read what Tidemark is; the introduction asks when it is closed.
		guard AutomationSettings.notifyAboutUpdates || AutomationSettings.weeklySummaryEnabled, !Welcome.isPending else { return }

		let center = UNUserNotificationCenter.current()
		center.getNotificationSettings { settings in
			guard settings.authorizationStatus == .notDetermined else { return }
			center.requestAuthorization(options: [.alert, .sound]) { _, _ in
				DispatchQueue.main.async {
					NotificationCenter.default.post(name: .notificationAuthorizationStatusDidChange, object: nil)
				}
			}
		}
	}

	/// Decides whether a notification is posted now, held until the quiet hours end, or dropped.
	///
	/// Pass `notifiedKeys` to drop a notification about updates the user already heard of; the
	/// weekly summary passes nil because repeating them is its purpose.
	static func decision(isEnabled: Bool, isMainWindowInUse: Bool, keys: Set<String>, notifiedKeys: Set<String>?, quietHours: QuietHours?, now: Date, calendar: Calendar) -> Decision {
		guard isEnabled, !isMainWindowInUse, !keys.isEmpty else { return .skip }
		if let notifiedKeys, keys.isSubset(of: notifiedKeys) { return .skip }
		if let quietHours, quietHours.contains(now, calendar: calendar) {
			return .deferUntil(quietHours.end(after: now, calendar: calendar))
		}
		return .post
	}

	/// Re-checks everything that waits for a time: after a wake, a settings change or a launch.
	private func reevaluate() {
		if notificationDeferred {
			notifyIfNeeded()
		}
		deliverWeeklySummaryIfDue()
		scheduleWeeklySummary()
	}

	private var isMainWindowInUse: Bool {
		let mainWindowVisible = NSApp.windows.contains { $0.identifier?.rawValue == "MainWindow" && $0.isVisible }
		return NSApp.isActive && mainWindowVisible
	}

	/// Posts a notification if the current set of updates contains something new.
	func notifyIfNeeded() {
		guard !notificationPending else { return }

		let apps = UpdateCheckCoordinator.shared.appProvider.visibleAppsWithUpdates
		let keys = Set(apps.map { Self.key(for: $0) })
		let decision = Self.decision(isEnabled: AutomationSettings.notifyAboutUpdates, isMainWindowInUse: isMainWindowInUse, keys: keys, notifiedKeys: AutomationSettings.lastNotifiedUpdateKeys, quietHours: AutomationSettings.quietHours, now: Date(), calendar: .current)

		switch decision {
		case .skip:
			notificationDeferred = false
			cancelQuietTimerIfIdle()
		case .deferUntil(let date):
			// The timer calls this method again, which reads the then current updates.
			notificationDeferred = true
			armQuietTimer(at: date)
		case .post:
			notificationDeferred = false
			cancelQuietTimerIfIdle()
			let content = UNMutableNotificationContent()
			content.title = apps.count == 1
				? NSLocalizedString("OneUpdateAvailable", value: "1 update available", comment: "Notification title shown when one app has an update.")
				: String(format: NSLocalizedString("UpdatesAvailable", value: "%d updates available", comment: "Notification title shown when multiple apps have updates. The placeholder is the number of apps."), apps.count)
			content.body = Self.nameList(for: apps)
			content.sound = .default

			notificationPending = true
			add(UNNotificationRequest(identifier: "LatestUpdatesAvailable", content: content, trigger: nil)) { [weak self] succeeded in
				self?.notificationPending = false
				if succeeded {
					AutomationSettings.lastNotifiedUpdateKeys = keys
				}
			}
		}
	}

	/// Posts the weekly summary if this week's is due.
	func deliverWeeklySummaryIfDue() {
		guard AutomationSettings.weeklySummaryEnabled, !summaryPending else { return }
		let now = Date()
		let calendar = Calendar.current
		guard AutomationSettings.weeklySummarySchedule.isDue(now: now, lastSent: AutomationSettings.lastWeeklySummaryDate, calendar: calendar) else { return }

		// Right after launch the list is still empty; wait for the first check instead of
		// counting this week as handled.
		let coordinator = UpdateCheckCoordinator.shared
		guard !coordinator.isChecking, coordinator.lastOutcome != nil || !coordinator.appProvider.visibleAppsWithUpdates.isEmpty else { return }

		let apps = coordinator.appProvider.visibleAppsWithUpdates
		let keys = Set(apps.map { Self.key(for: $0) })
		let decision = Self.decision(isEnabled: true, isMainWindowInUse: isMainWindowInUse, keys: keys, notifiedKeys: nil, quietHours: AutomationSettings.quietHours, now: now, calendar: calendar)

		switch decision {
		case .deferUntil(let date):
			summaryDeferred = true
			armQuietTimer(at: date)
		case .skip:
			// Nothing to list, or the user is looking at the list: this week is handled.
			AutomationSettings.lastWeeklySummaryDate = now
			summaryDeferred = false
			cancelQuietTimerIfIdle()
		case .post:
			AutomationSettings.lastWeeklySummaryDate = now
			summaryDeferred = false
			cancelQuietTimerIfIdle()

			let content = UNMutableNotificationContent()
			content.title = NSLocalizedString("WeeklySummaryTitle", value: "Weekly summary", comment: "Title of the weekly notification listing the updates still waiting.")
			let names = Self.nameList(for: apps)
			content.body = apps.count == 1
				? String(format: NSLocalizedString("WeeklySummaryOneUpdate", value: "1 update waiting: %@", comment: "Weekly summary notification body for one update. The placeholder is the app name."), names)
				: String(format: NSLocalizedString("WeeklySummaryUpdates", value: "%d updates waiting: %@", comment: "Weekly summary notification body. The first placeholder is the number of apps, the second a list of app names."), apps.count, names)
			content.sound = .default

			summaryPending = true
			add(UNNotificationRequest(identifier: "TidemarkWeeklySummary", content: content, trigger: nil)) { [weak self] _ in
				self?.summaryPending = false
			}
		}
	}

	/// Re-arms the one-shot timer for the next weekly summary.
	func scheduleWeeklySummary() {
		summaryTimer?.invalidate()
		summaryTimer = nil
		guard AutomationSettings.weeklySummaryEnabled else { return }

		let next = AutomationSettings.weeklySummarySchedule.nextOccurrence(after: Date(), calendar: .current)
		let timer = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
			self?.summaryTimer = nil
			self?.deliverWeeklySummaryIfDue()
			self?.scheduleWeeklySummary()
		}
		RunLoop.main.add(timer, forMode: .common)
		summaryTimer = timer
	}

	/// Arms the single timer that releases what the quiet hours held back.
	private func armQuietTimer(at date: Date) {
		quietTimer?.invalidate()
		let timer = Timer(fire: date.addingTimeInterval(Self.quietEndMargin), interval: 0, repeats: false) { [weak self] _ in
			guard let self else { return }
			self.quietTimer = nil
			if self.notificationDeferred {
				self.notifyIfNeeded()
			}
			if self.summaryDeferred {
				self.deliverWeeklySummaryIfDue()
			}
		}
		RunLoop.main.add(timer, forMode: .common)
		quietTimer = timer
	}

	private func cancelQuietTimerIfIdle() {
		guard !notificationDeferred, !summaryDeferred else { return }
		quietTimer?.invalidate()
		quietTimer = nil
	}

	/// Adds the request if notifications are allowed; reports whether it was added.
	private func add(_ request: UNNotificationRequest, completion: @escaping (Bool) -> Void) {
		let center = UNUserNotificationCenter.current()
		center.getNotificationSettings { settings in
			guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
				DispatchQueue.main.async { completion(false) }
				return
			}
			center.add(request) { error in
				DispatchQueue.main.async { completion(error == nil) }
			}
		}
	}

	/// The first three app names, followed by how many more there are.
	private static func nameList(for apps: [App]) -> String {
		self.nameList(for: apps.map { $0.bundle.name })
	}

	static func nameList(for apps: [String]) -> String {
		var body = ListFormatter.localizedString(byJoining: Array(apps.prefix(3)))
		if apps.count > 3 {
			body += " " + String(format: NSLocalizedString("AndMoreUpdates", value: "and %d more", comment: "Notification body suffix. The placeholder is the number of additional apps with updates."), apps.count - 3)
		}
		return body
	}

	private static func key(for app: App) -> String {
		let version = app.remoteVersion
		return "\(app.bundleIdentifier)|\(version?.versionNumber ?? "")|\(version?.buildNumber ?? "")"
	}


	// MARK: - UNUserNotificationCenterDelegate

	func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
		completionHandler([.banner])
	}

	func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
		DispatchQueue.main.async {
			AutomationController.shared.showMainWindow()
		}
		completionHandler()
	}

}

/// Owns the menu bar item, the scheduler and the notifier.
final class AutomationController {

	static let shared = AutomationController()

	private var menuBarController: MenuBarController?
	private let scheduler = UpdateScheduler()
	private var settingsObserver: NSObjectProtocol?
	private var hasStarted = false

	/// Wires up background behavior after launch.
	func start(with mainWindowController: MainWindowController?) {
		guard !hasStarted else { return }
		hasStarted = true

		AutomationSettings.registerDefaults()
		UpdateNotifier.shared.start()
		MainActor.assumeIsolated { AutoInstaller.shared.start() }
		menuBarController = MenuBarController(mainWindowController: mainWindowController)

		settingsObserver = NotificationCenter.default.addObserver(forName: .automationSettingsDidChange, object: nil, queue: .main) { [weak self] _ in
			self?.applySettings()
		}

		applySettings()
		scheduler.start()
	}

	/// Applies the current preferences to the menu bar item and the scheduler.
	private func applySettings() {
		menuBarController?.isEnabled = AutomationSettings.showInMenuBar

		if AutomationSettings.automaticallyChecksForUpdates || AutomationSettings.weeklySummaryEnabled {
			UpdateNotifier.shared.requestAuthorizationIfNeeded()
		}
		if AutomationSettings.automaticallyChecksForUpdates {
			scheduler.reschedule()
		} else {
			scheduler.stop()
		}
	}

	/// Brings the main window to the front.
	func showMainWindow() {
		menuBarController?.showMainWindow()
	}

}