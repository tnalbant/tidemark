//
//  ScanStatusFormatter.swift
//  Latest
//

import Foundation

/// Localized, relative descriptions of the update checking schedule.
enum ScanStatusFormatter {

	/// A description such as "Last checked 5 minutes ago".
	static func lastCheckedText(for date: Date, relativeTo now: Date = Date()) -> String {
		let formatter = RelativeDateTimeFormatter()
		formatter.dateTimeStyle = .named
		formatter.unitsStyle = .full
		let relativeDate = formatter.localizedString(for: date, relativeTo: now)
		return String(format: NSLocalizedString("LastCheckedFormat", value: "Last checked %@", comment: "Update check timestamp. The placeholder is a relative date."), relativeDate)
	}

	/// A description of the next automatic check, or that automatic checks are disabled.
	static func nextCheckText(lastCheck: Date?, interval: TimeInterval, isChecking: Bool, now: Date = Date()) -> String {
		guard AutomationSettings.automaticallyChecksForUpdates else {
			return NSLocalizedString("AutomaticChecksDisabled", value: "Automatic checks are off", comment: "Menu bar status when automatic update checks are disabled.")
		}

		let nextCheck = isChecking ? now.addingTimeInterval(interval) : lastCheck?.addingTimeInterval(interval)
		guard let nextCheck else {
			return NSLocalizedString("AutomaticCheckDueNow", value: "Automatic check due now", comment: "Menu bar status when an automatic check should run immediately.")
		}

		let remaining = nextCheck.timeIntervalSince(now)
		guard remaining > 0 else {
			return NSLocalizedString("AutomaticCheckDueNow", value: "Automatic check due now", comment: "Menu bar status when an automatic check should run immediately.")
		}

		let duration: String
		if remaining < 60 {
			duration = NSLocalizedString("LessThanAMinute", value: "less than a minute", comment: "Relative duration shorter than one minute.")
		} else {
			let formatter = DateComponentsFormatter()
			formatter.allowedUnits = [.day, .hour, .minute]
			formatter.maximumUnitCount = 1
			formatter.unitsStyle = .full
			duration = formatter.string(from: remaining) ?? ""
		}

		return String(format: NSLocalizedString("NextAutomaticCheckFormat", value: "Next automatic check in %@", comment: "Menu bar status. The placeholder is a relative duration."), duration)
	}

}