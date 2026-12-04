//
//  AutomationSettings.swift
//  Latest
//

import Foundation

extension Notification.Name {

	/// Posted when a setting that controls background behavior changes.
	static let automationSettingsDidChange = Notification.Name("AutomationSettingsDidChange")

	/// Posted after macOS answers the notification permission request.
	static let notificationAuthorizationStatusDidChange = Notification.Name("NotificationAuthorizationStatusDidChange")

}

/// Preferences for background update checks and the menu bar item.
enum AutomationSettings {

	private enum Key {
		static let showInMenuBar = "ShowInMenuBar"
		static let automaticallyChecksForUpdates = "AutomaticallyCheckForUpdates"
		static let checkIntervalHours = "AutomaticCheckIntervalHours"
		static let notifyAboutUpdates = "NotifyAboutUpdates"
		static let lastCheckDate = "LastAutomaticCheckDate"
		static let lastNotifiedUpdates = "LastNotifiedUpdates"
		static let quietHoursEnabled = "QuietHoursEnabled"
		static let quietHoursStart = "QuietHoursStart"
		static let quietHoursEnd = "QuietHoursEnd"
		static let weeklySummaryEnabled = "WeeklySummaryEnabled"
		static let weeklySummaryWeekday = "WeeklySummaryWeekday"
		static let weeklySummaryHour = "WeeklySummaryHour"
		static let lastWeeklySummaryDate = "LastWeeklySummaryDate"
	}

	/// Intervals offered in the settings, in hours.
	static let availableCheckIntervals = [1, 6, 12, 24, 168]

	/// Registers the defaults used before the user changes anything.
	static func registerDefaults() {
		UserDefaults.standard.register(defaults: [
			Key.showInMenuBar: true,
			Key.automaticallyChecksForUpdates: true,
			Key.checkIntervalHours: 24,
			Key.notifyAboutUpdates: true,
			Key.quietHoursStart: 22,
			Key.quietHoursEnd: 8,
			Key.weeklySummaryWeekday: 2,
			Key.weeklySummaryHour: 10
		])
	}

	/// Whether the app stays available from the menu bar after its window is closed.
	static var showInMenuBar: Bool {
		get { UserDefaults.standard.bool(forKey: Key.showInMenuBar) }
		set { set(newValue, forKey: Key.showInMenuBar) }
	}

	/// Whether Latest checks for updates on its own while it is running.
	static var automaticallyChecksForUpdates: Bool {
		get { UserDefaults.standard.bool(forKey: Key.automaticallyChecksForUpdates) }
		set { set(newValue, forKey: Key.automaticallyChecksForUpdates) }
	}

	/// Whether a notification is shown when new updates are found in the background.
	static var notifyAboutUpdates: Bool {
		get { UserDefaults.standard.bool(forKey: Key.notifyAboutUpdates) }
		set { set(newValue, forKey: Key.notifyAboutUpdates) }
	}

	/// The interval between automatic checks, in hours.
	static var checkIntervalHours: Int {
		get {
			let hours = UserDefaults.standard.integer(forKey: Key.checkIntervalHours)
			return availableCheckIntervals.contains(hours) ? hours : 24
		}
		set {
			guard availableCheckIntervals.contains(newValue) else { return }
			set(newValue, forKey: Key.checkIntervalHours)
		}
	}

	/// The interval between automatic checks, in seconds.
	static var checkInterval: TimeInterval {
		return TimeInterval(checkIntervalHours) * 60 * 60
	}

	/// The date of the last finished check.
	///
	/// This is written without posting a settings change notification, so the scheduler can record
	/// a check without immediately rescheduling itself.
	static var lastCheckDate: Date? {
		get {
			let value = UserDefaults.standard.double(forKey: Key.lastCheckDate)
			return value > 0 ? Date(timeIntervalSinceReferenceDate: value) : nil
		}
		set {
			UserDefaults.standard.set(newValue?.timeIntervalSinceReferenceDate ?? 0, forKey: Key.lastCheckDate)
		}
	}

	/// How many full checks in a row failed completely. Kept in memory only: a new launch starts fresh.
	nonisolated(unsafe) static var consecutiveFailedChecks = 0

	/// When the most recent failed full check ended.
	nonisolated(unsafe) static var lastFailedCheckDate: Date?

	/// The wait before the next automatic attempt after the given number of failed checks in a row.
	///
	/// A check that failed as a whole (e.g. while offline) never sets `lastCheckDate`, so without a
	/// back-off the scheduler would repeat a full scan every 30 seconds. The wait doubles from
	/// 30 seconds up to one hour.
	static func retryDelay(afterFailures failures: Int) -> TimeInterval {
		guard failures > 0 else { return 0 }
		return min(30 * pow(2, Double(min(failures - 1, 7))), 3600)
	}

	/// Records how a full check ended, to space out the next attempts after failures.
	static func recordCheckResult(failed: Bool, at date: Date = Date()) {
		if failed {
			consecutiveFailedChecks += 1
			lastFailedCheckDate = date
		} else {
			consecutiveFailedChecks = 0
			lastFailedCheckDate = nil
		}
	}

	/// The earliest time the next automatic attempt may start after failed checks.
	static var retryNotBefore: Date? {
		guard consecutiveFailedChecks > 0, let last = lastFailedCheckDate else { return nil }
		return last.addingTimeInterval(retryDelay(afterFailures: consecutiveFailedChecks))
	}

	/// Whether an automatic check should run now.
	static var isCheckDue: Bool {
		if let notBefore = retryNotBefore, Date() < notBefore { return false }
		return isCheckDue(enabled: automaticallyChecksForUpdates, lastCheck: lastCheckDate, interval: checkInterval, now: Date())
	}

	static func isCheckDue(enabled: Bool, lastCheck: Date?, interval: TimeInterval, now: Date) -> Bool {
		guard enabled else { return false }
		guard let lastCheck else { return true }
		return now.timeIntervalSince(lastCheck) >= interval
	}

	/// Identifiers of the updates the user was already notified about.
	static var lastNotifiedUpdateKeys: Set<String> {
		get { Set(UserDefaults.standard.stringArray(forKey: Key.lastNotifiedUpdates) ?? []) }
		set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: Key.lastNotifiedUpdates) }
	}

	// MARK: - Quiet hours

	/// Whether notifications are held back during the quiet hours.
	static var quietHoursEnabled: Bool {
		get { UserDefaults.standard.bool(forKey: Key.quietHoursEnabled) }
		set { set(newValue, forKey: Key.quietHoursEnabled) }
	}

	/// The hour (0 to 23) at which the quiet hours begin.
	static var quietHoursStart: Int {
		get { storedInt(forKey: Key.quietHoursStart, in: 0...23, default: 22) }
		set {
			guard (0...23).contains(newValue) else { return }
			set(newValue, forKey: Key.quietHoursStart)
		}
	}

	/// The hour (0 to 23) at which the quiet hours end.
	static var quietHoursEnd: Int {
		get { storedInt(forKey: Key.quietHoursEnd, in: 0...23, default: 8) }
		set {
			guard (0...23).contains(newValue) else { return }
			set(newValue, forKey: Key.quietHoursEnd)
		}
	}

	/// The quiet hours in effect, or nil when they are off or cover no time.
	static var quietHours: QuietHours? {
		guard quietHoursEnabled else { return nil }
		let hours = QuietHours(start: quietHoursStart, end: quietHoursEnd)
		return hours.isActive ? hours : nil
	}

	// MARK: - Weekly summary

	/// Whether a weekly summary notification is sent.
	///
	/// Turning it on counts the moment as already handled, so the first summary arrives at the next
	/// occurrence instead of immediately for one in the past.
	static var weeklySummaryEnabled: Bool {
		get { UserDefaults.standard.bool(forKey: Key.weeklySummaryEnabled) }
		set {
			if newValue && !weeklySummaryEnabled {
				lastWeeklySummaryDate = Date()
			}
			set(newValue, forKey: Key.weeklySummaryEnabled)
		}
	}

	/// The weekday of the summary, 1 (Sunday) to 7 (Saturday).
	static var weeklySummaryWeekday: Int {
		get { storedInt(forKey: Key.weeklySummaryWeekday, in: 1...7, default: 2) }
		set {
			guard (1...7).contains(newValue) else { return }
			lastWeeklySummaryDate = Date()
			set(newValue, forKey: Key.weeklySummaryWeekday)
		}
	}

	/// The hour (0 to 23) of the summary.
	static var weeklySummaryHour: Int {
		get { storedInt(forKey: Key.weeklySummaryHour, in: 0...23, default: 10) }
		set {
			guard (0...23).contains(newValue) else { return }
			lastWeeklySummaryDate = Date()
			set(newValue, forKey: Key.weeklySummaryHour)
		}
	}

	/// The schedule built from the weekday and hour settings.
	static var weeklySummarySchedule: WeeklySummarySchedule {
		return WeeklySummarySchedule(weekday: weeklySummaryWeekday, hour: weeklySummaryHour)
	}

	/// When the last weekly summary was sent or skipped.
	///
	/// This is written without posting a settings change notification, like `lastCheckDate`.
	static var lastWeeklySummaryDate: Date? {
		get {
			let value = UserDefaults.standard.double(forKey: Key.lastWeeklySummaryDate)
			return value > 0 ? Date(timeIntervalSinceReferenceDate: value) : nil
		}
		set {
			UserDefaults.standard.set(newValue?.timeIntervalSinceReferenceDate ?? 0, forKey: Key.lastWeeklySummaryDate)
		}
	}

	/// An integer setting, or the default when it is missing or outside the range.
	private static func storedInt(forKey key: String, in range: ClosedRange<Int>, default fallback: Int) -> Int {
		guard let value = UserDefaults.standard.object(forKey: key) as? Int, range.contains(value) else { return fallback }
		return value
	}

	private static func set(_ value: Any, forKey key: String) {
		UserDefaults.standard.set(value, forKey: key)
		DispatchQueue.main.async {
			NotificationCenter.default.post(name: .automationSettingsDidChange, object: nil)
		}
	}

}