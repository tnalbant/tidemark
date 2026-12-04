//
//  QuietHours.swift
//  Latest
//

import Foundation

/// A daily time range, in whole hours, during which notifications are held back.
///
/// The range starts at the beginning of `start` and ends at the beginning of `end`, so `end` is
/// exclusive. It may cross midnight (22 to 8). Equal hours mean there is no quiet time.
struct QuietHours: Equatable {

	/// The hour (0 to 23) at which the quiet time begins.
	var start: Int

	/// The hour (0 to 23) at which the quiet time ends.
	var end: Int

	/// Whether the range covers any time at all.
	var isActive: Bool {
		return start != end
	}

	/// Whether the date falls inside the quiet time, in the calendar's time zone.
	func contains(_ date: Date, calendar: Calendar) -> Bool {
		guard isActive else { return false }
		let hour = calendar.component(.hour, from: date)
		if start < end {
			return hour >= start && hour < end
		}
		return hour >= start || hour < end
	}

	/// The next moment the quiet time ends after the given date.
	///
	/// Uses calendar matching instead of adding seconds, so days with a daylight saving change
	/// still end at the right wall clock time.
	func end(after date: Date, calendar: Calendar) -> Date {
		let components = DateComponents(hour: end, minute: 0, second: 0)
		return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
			?? date.addingTimeInterval(3600)
	}

}

/// The weekly moment at which the summary notification is due.
struct WeeklySummarySchedule: Equatable {

	/// The calendar weekday, 1 (Sunday) to 7 (Saturday).
	var weekday: Int

	/// The hour of the day (0 to 23).
	var hour: Int

	private var components: DateComponents {
		return DateComponents(hour: hour, minute: 0, second: 0, weekday: weekday)
	}

	/// The latest occurrence that is not after `now`.
	func mostRecentOccurrence(onOrBefore now: Date, calendar: Calendar) -> Date {
		// A backward search excludes the given date, so start one second later to include it.
		return calendar.nextDate(after: now.addingTimeInterval(1), matching: components, matchingPolicy: .nextTime, direction: .backward)
			?? now
	}

	/// The first occurrence after `date`.
	func nextOccurrence(after date: Date, calendar: Calendar) -> Date {
		return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
			?? date.addingTimeInterval(7 * 24 * 3600)
	}

	/// Whether a summary should be sent: the latest occurrence has passed and was not handled yet.
	func isDue(now: Date, lastSent: Date?, calendar: Calendar) -> Bool {
		let occurrence = mostRecentOccurrence(onOrBefore: now, calendar: calendar)
		guard now >= occurrence else { return false }
		guard let lastSent else { return true }
		return lastSent < occurrence
	}

}
