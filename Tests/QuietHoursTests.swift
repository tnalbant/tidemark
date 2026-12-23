import XCTest
@testable import Latest

final class AutomaticInstallNotificationTests: XCTestCase {
	func testNotificationNamesTheUpdatedApps() {
		XCTAssertNotEqual(UpdateNotifier.installedTitle(count: 1), UpdateNotifier.installedTitle(count: 2))
		XCTAssertTrue(UpdateNotifier.installedTitle(count: 4).contains("4"))
		let body = UpdateNotifier.nameList(for: ["A", "B", "C", "D"])
		XCTAssertTrue(body.contains("A") && body.contains("C") && !body.contains("D"))
		XCTAssertTrue(body.contains("1"))
	}
}

final class QuietHoursTests: XCTestCase {

	private var calendar: Calendar = {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(identifier: "UTC")!
		return calendar
	}()

	private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, calendar: Calendar? = nil) -> Date {
		let calendar = calendar ?? self.calendar
		return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
	}

	// MARK: - QuietHours

	func testOvernightRange() {
		let hours = QuietHours(start: 22, end: 8)
		XCTAssertTrue(hours.contains(date(2026, 5, 4, 23), calendar: calendar))
		XCTAssertTrue(hours.contains(date(2026, 5, 4, 22), calendar: calendar))
		XCTAssertTrue(hours.contains(date(2026, 5, 5, 0), calendar: calendar))
		XCTAssertTrue(hours.contains(date(2026, 5, 5, 7, 59), calendar: calendar))
		XCTAssertFalse(hours.contains(date(2026, 5, 5, 8), calendar: calendar))
		XCTAssertFalse(hours.contains(date(2026, 5, 4, 21, 59), calendar: calendar))
	}

	func testSameDayRange() {
		let hours = QuietHours(start: 13, end: 15)
		XCTAssertFalse(hours.contains(date(2026, 5, 4, 12, 59), calendar: calendar))
		XCTAssertTrue(hours.contains(date(2026, 5, 4, 13), calendar: calendar))
		XCTAssertTrue(hours.contains(date(2026, 5, 4, 14, 59), calendar: calendar))
		XCTAssertFalse(hours.contains(date(2026, 5, 4, 15), calendar: calendar))
	}

	func testEqualStartAndEndNeverContains() {
		let hours = QuietHours(start: 9, end: 9)
		XCTAssertFalse(hours.isActive)
		for hour in 0..<24 {
			XCTAssertFalse(hours.contains(date(2026, 5, 4, hour), calendar: calendar))
		}
	}

	func testEndAfterDate() {
		let hours = QuietHours(start: 22, end: 8)
		XCTAssertEqual(hours.end(after: date(2026, 5, 4, 23), calendar: calendar), date(2026, 5, 5, 8))
		XCTAssertEqual(hours.end(after: date(2026, 5, 5, 3), calendar: calendar), date(2026, 5, 5, 8))
	}

	func testEndAcrossDaylightSavingChange() {
		var berlin = Calendar(identifier: .gregorian)
		berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
		// Clocks went forward on Sunday 29 March 2026 (02:00 became 03:00).
		let hours = QuietHours(start: 22, end: 8)
		let night = date(2026, 3, 28, 23, calendar: berlin)
		XCTAssertTrue(hours.contains(night, calendar: berlin))
		let end = hours.end(after: night, calendar: berlin)
		XCTAssertEqual(end, date(2026, 3, 29, 8, calendar: berlin))
		// Only 8 hours of wall clock time have passed since 23:00 minus the skipped hour.
		XCTAssertEqual(end.timeIntervalSince(night), 8 * 3600)

		// An end hour that does not exist that day moves to the next valid time.
		let skipped = QuietHours(start: 0, end: 2)
		let early = date(2026, 3, 29, 0, 30, calendar: berlin)
		XCTAssertEqual(skipped.end(after: early, calendar: berlin), date(2026, 3, 29, 3, calendar: berlin))
	}

	// MARK: - WeeklySummarySchedule

	/// Monday 10:00.
	private let monday = WeeklySummarySchedule(weekday: 2, hour: 10)

	func testMostRecentOccurrenceAcrossWeekBoundary() {
		// 2026-05-04 is a Monday.
		XCTAssertEqual(monday.mostRecentOccurrence(onOrBefore: date(2026, 5, 6, 12), calendar: calendar), date(2026, 5, 4, 10))
		XCTAssertEqual(monday.mostRecentOccurrence(onOrBefore: date(2026, 5, 4, 9, 59), calendar: calendar), date(2026, 4, 27, 10))
		XCTAssertEqual(monday.mostRecentOccurrence(onOrBefore: date(2026, 5, 4, 10), calendar: calendar), date(2026, 5, 4, 10))
		XCTAssertEqual(monday.mostRecentOccurrence(onOrBefore: date(2026, 5, 3, 23), calendar: calendar), date(2026, 4, 27, 10))
	}

	func testNextOccurrence() {
		XCTAssertEqual(monday.nextOccurrence(after: date(2026, 5, 4, 9), calendar: calendar), date(2026, 5, 4, 10))
		XCTAssertEqual(monday.nextOccurrence(after: date(2026, 5, 4, 10), calendar: calendar), date(2026, 5, 11, 10))
		XCTAssertEqual(monday.nextOccurrence(after: date(2026, 5, 6, 12), calendar: calendar), date(2026, 5, 11, 10))
	}

	func testIsDue() {
		let sentAt = date(2026, 5, 4, 10, 1)
		XCTAssertTrue(monday.isDue(now: date(2026, 5, 4, 10, 1), lastSent: nil, calendar: calendar))
		XCTAssertFalse(monday.isDue(now: date(2026, 5, 4, 10, 2), lastSent: sentAt, calendar: calendar))
		XCTAssertFalse(monday.isDue(now: date(2026, 5, 10, 23), lastSent: sentAt, calendar: calendar))
		XCTAssertFalse(monday.isDue(now: date(2026, 5, 11, 9, 59), lastSent: sentAt, calendar: calendar))
		XCTAssertTrue(monday.isDue(now: date(2026, 5, 11, 10), lastSent: sentAt, calendar: calendar))
		// A missed week is caught up once.
		XCTAssertTrue(monday.isDue(now: date(2026, 5, 20, 8), lastSent: sentAt, calendar: calendar))
	}

	func testNotDueBeforeFirstOccurrenceAfterEnabling() {
		let enabledAt = date(2026, 5, 6, 12)
		XCTAssertFalse(monday.isDue(now: date(2026, 5, 6, 12), lastSent: enabledAt, calendar: calendar))
		XCTAssertFalse(monday.isDue(now: date(2026, 5, 11, 9), lastSent: enabledAt, calendar: calendar))
		XCTAssertTrue(monday.isDue(now: date(2026, 5, 11, 10, 5), lastSent: enabledAt, calendar: calendar))
	}

	// MARK: - Notifier decision

	private func decision(enabled: Bool = true, windowInUse: Bool = false, keys: Set<String> = ["a|1|1"], notified: Set<String>? = [], quiet: QuietHours? = nil, now: Date) -> UpdateNotifier.Decision {
		return UpdateNotifier.decision(isEnabled: enabled, isMainWindowInUse: windowInUse, keys: keys, notifiedKeys: notified, quietHours: quiet, now: now, calendar: calendar)
	}

	func testDecisionDefersInsideQuietHours() {
		let quiet = QuietHours(start: 22, end: 8)
		XCTAssertEqual(decision(quiet: quiet, now: date(2026, 5, 4, 23)), .deferUntil(date(2026, 5, 5, 8)))
	}

	func testDecisionPostsOutsideQuietHours() {
		let quiet = QuietHours(start: 22, end: 8)
		XCTAssertEqual(decision(quiet: quiet, now: date(2026, 5, 4, 12)), .post)
		XCTAssertEqual(decision(quiet: nil, now: date(2026, 5, 4, 23)), .post)
	}

	func testDecisionSkips() {
		let now = date(2026, 5, 4, 12)
		XCTAssertEqual(decision(windowInUse: true, now: now), .skip)
		XCTAssertEqual(decision(enabled: false, now: now), .skip)
		XCTAssertEqual(decision(keys: [], now: now), .skip)
		XCTAssertEqual(decision(keys: ["a|1|1"], notified: ["a|1|1", "b|2|2"], now: now), .skip)
		XCTAssertEqual(decision(keys: ["a|1|1", "c|3|3"], notified: ["a|1|1"], now: now), .post)
	}

	func testSummaryIgnoresNotifiedKeys() {
		XCTAssertEqual(decision(keys: ["a|1|1"], notified: nil, now: date(2026, 5, 4, 12)), .post)
	}

	// MARK: - Settings

	private let keys = ["QuietHoursEnabled", "QuietHoursStart", "QuietHoursEnd", "WeeklySummaryEnabled", "WeeklySummaryWeekday", "WeeklySummaryHour", "LastWeeklySummaryDate"]
	private var savedValues = [String: Any]()

	override func setUp() {
		super.setUp()
		savedValues = [:]
		for key in keys {
			if let value = UserDefaults.standard.object(forKey: key) { savedValues[key] = value }
			UserDefaults.standard.removeObject(forKey: key)
		}
	}

	override func tearDown() {
		for key in keys {
			if let value = savedValues[key] {
				UserDefaults.standard.set(value, forKey: key)
			} else {
				UserDefaults.standard.removeObject(forKey: key)
			}
		}
		super.tearDown()
	}

	func testSettingsDefaults() {
		XCTAssertFalse(AutomationSettings.quietHoursEnabled)
		XCTAssertEqual(AutomationSettings.quietHoursStart, 22)
		XCTAssertEqual(AutomationSettings.quietHoursEnd, 8)
		XCTAssertNil(AutomationSettings.quietHours)
		XCTAssertFalse(AutomationSettings.weeklySummaryEnabled)
		XCTAssertEqual(AutomationSettings.weeklySummaryWeekday, 2)
		XCTAssertEqual(AutomationSettings.weeklySummaryHour, 10)
		XCTAssertNil(AutomationSettings.lastWeeklySummaryDate)
	}

	func testOutOfRangeValuesFallBackToDefaults() {
		UserDefaults.standard.set(24, forKey: "QuietHoursStart")
		UserDefaults.standard.set(-1, forKey: "QuietHoursEnd")
		UserDefaults.standard.set(8, forKey: "WeeklySummaryWeekday")
		UserDefaults.standard.set(99, forKey: "WeeklySummaryHour")
		XCTAssertEqual(AutomationSettings.quietHoursStart, 22)
		XCTAssertEqual(AutomationSettings.quietHoursEnd, 8)
		XCTAssertEqual(AutomationSettings.weeklySummaryWeekday, 2)
		XCTAssertEqual(AutomationSettings.weeklySummaryHour, 10)
	}

	func testQuietHoursAreNilWhenStartEqualsEnd() {
		AutomationSettings.quietHoursEnabled = true
		AutomationSettings.quietHoursStart = 9
		AutomationSettings.quietHoursEnd = 9
		XCTAssertNil(AutomationSettings.quietHours)
		AutomationSettings.quietHoursEnd = 10
		XCTAssertEqual(AutomationSettings.quietHours, QuietHours(start: 9, end: 10))
	}

	func testEnablingWeeklySummaryMarksNowAsHandled() {
		let before = Date()
		AutomationSettings.weeklySummaryEnabled = true
		let marked = AutomationSettings.lastWeeklySummaryDate
		XCTAssertNotNil(marked)
		XCTAssertGreaterThanOrEqual(marked!, before.addingTimeInterval(-1))
	}
}
