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
		if isAutomaticCheckRunning {
			isAutomaticCheckRunning = false
			UpdateNotifier.shared.notifyIfNeeded()
		}

		reschedule()
	}

}

/// Shows a notification when a background check finds new updates.
final class UpdateNotifier: NSObject, UNUserNotificationCenterDelegate {

	static let shared = UpdateNotifier()

	private var hasStarted = false
	private var notificationPending = false

	/// Installs the notification delegate.
	func start() {
		guard !hasStarted else { return }
		hasStarted = true
		UNUserNotificationCenter.current().delegate = self
	}

	/// Asks for permission the first time notifications are enabled.
	func requestAuthorizationIfNeeded() {
		guard AutomationSettings.notifyAboutUpdates else { return }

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

	/// Posts a notification if the current set of updates contains something new.
	func notifyIfNeeded() {
		guard AutomationSettings.notifyAboutUpdates else { return }
		let mainWindowVisible = NSApp.windows.contains { $0.identifier?.rawValue == "MainWindow" && $0.isVisible }
		guard !NSApp.isActive || !mainWindowVisible else { return }
		guard !notificationPending else { return }

		let apps = UpdateCheckCoordinator.shared.appProvider.visibleAppsWithUpdates
		guard !apps.isEmpty else { return }

		let keys = Set(apps.map { Self.key(for: $0) })
		let notifiedKeys = AutomationSettings.lastNotifiedUpdateKeys
		guard !keys.isSubset(of: notifiedKeys) else { return }

		let count = apps.count
		let content = UNMutableNotificationContent()
		content.title = count == 1
			? NSLocalizedString("OneUpdateAvailable", value: "1 update available", comment: "Notification title shown when one app has an update.")
			: String(format: NSLocalizedString("UpdatesAvailable", value: "%d updates available", comment: "Notification title shown when multiple apps have updates. The placeholder is the number of apps."), count)

		var body = ListFormatter.localizedString(byJoining: apps.prefix(3).map { $0.bundle.name })
		if count > 3 {
			body += " " + String(format: NSLocalizedString("AndMoreUpdates", value: "and %d more", comment: "Notification body suffix. The placeholder is the number of additional apps with updates."), count - 3)
		}
		content.body = body
		content.sound = .default

		let request = UNNotificationRequest(identifier: "LatestUpdatesAvailable", content: content, trigger: nil)
		notificationPending = true
		let center = UNUserNotificationCenter.current()
		center.getNotificationSettings { settings in
			guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
				DispatchQueue.main.async { self.notificationPending = false }
				return
			}
			center.add(request) { error in
				DispatchQueue.main.async {
					self.notificationPending = false
					if error == nil {
						AutomationSettings.lastNotifiedUpdateKeys = keys
					}
				}
			}
		}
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

		if AutomationSettings.automaticallyChecksForUpdates {
			UpdateNotifier.shared.requestAuthorizationIfNeeded()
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