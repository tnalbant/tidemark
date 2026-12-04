//
//  SnoozedUpdates.swift
//  Latest
//

import AppKit

private let SnoozedUpdatesKey = "SnoozedUpdatesKey"

extension Notification.Name {

	/// Posted after a snooze was set, cancelled or expired. Observers refresh whatever depends on pending updates.
	static let snoozedUpdatesDidChange = Notification.Name("LatestSnoozedUpdatesDidChange")

}

/// Stores the apps whose available update the user snoozed, and until when.
///
/// A snooze is not tied to a version: it hides whatever update is available until the date has passed.
/// Expired entries count as not snoozed even before `pruneExpired` removes them.
enum SnoozedUpdates {

	/// The durations offered to the user.
	enum Duration: CaseIterable {
		case oneWeek
		case twoWeeks
		case oneMonth

		/// The menu title of the duration.
		var title: String {
			switch self {
			case .oneWeek:
				return NSLocalizedString("SnoozeOneWeek", value: "1 Week", comment: "Snooze duration in the menu that hides an update for one week.")
			case .twoWeeks:
				return NSLocalizedString("SnoozeTwoWeeks", value: "2 Weeks", comment: "Snooze duration in the menu that hides an update for two weeks.")
			case .oneMonth:
				return NSLocalizedString("SnoozeOneMonth", value: "1 Month", comment: "Snooze duration in the menu that hides an update for one month.")
			}
		}

		/// The end of a snooze that starts at the given date, counted in calendar days and months.
		func end(from date: Date = Date(), calendar: Calendar = .current) -> Date {
			let end: Date?
			switch self {
			case .oneWeek:
				end = calendar.date(byAdding: .day, value: 7, to: date)
			case .twoWeeks:
				end = calendar.date(byAdding: .day, value: 14, to: date)
			case .oneMonth:
				end = calendar.date(byAdding: .month, value: 1, to: date)
			}
			return end ?? date.addingTimeInterval(7 * 24 * 3600)
		}
	}

	/// Serializes read-modify-write cycles, as snoozes can come from several threads.
	private static let lock = NSLock()

	/// The defaults the snoozes are stored in. Tests replace it with a throwaway suite.
	nonisolated(unsafe) static var defaults: UserDefaults = .standard {
		didSet {
			lock.lock()
			raw = nil
			parsed = nil
			lock.unlock()
		}
	}

	/// The stored object the parsed copy was made from. Guarded by `lock`.
	nonisolated(unsafe) private static var raw: AnyObject?

	/// The parsed copy, `nil` if there is none yet. Guarded by `lock`.
	nonisolated(unsafe) private static var parsed: [String: Double]?

	/// Until when the update of the bundle is snoozed, or `nil` if it is not snoozed or the snooze has expired.
	static func snoozedUntil(_ bundleIdentifier: String, now: Date = Date()) -> Date? {
		lock.lock()
		defer { lock.unlock() }
		guard let seconds = self.stored()?[bundleIdentifier] else { return nil }
		let date = Date(timeIntervalSinceReferenceDate: seconds)
		return date > now ? date : nil
	}

	/// Whether the update of the bundle is snoozed.
	static func isSnoozed(_ bundleIdentifier: String, now: Date = Date()) -> Bool {
		return self.snoozedUntil(bundleIdentifier, now: now) != nil
	}

	/// All snoozes that have not expired.
	static func all(now: Date = Date()) -> [String: Date] {
		lock.lock()
		defer { lock.unlock() }
		var result = [String: Date]()
		for (identifier, seconds) in self.stored() ?? [:] {
			let date = Date(timeIntervalSinceReferenceDate: seconds)
			if date > now { result[identifier] = date }
		}
		return result
	}

	/// Snoozes the update of the bundle until the given date.
	static func snooze(_ bundleIdentifier: String, until date: Date) {
		lock.lock()
		// Unreadable stored data is left alone instead of being replaced by a single entry.
		guard var values = self.stored() else {
			lock.unlock()
			return
		}
		values[bundleIdentifier] = date.timeIntervalSinceReferenceDate
		self.write(values)
		lock.unlock()
		NotificationCenter.default.post(name: .snoozedUpdatesDidChange, object: nil)
	}

	/// Removes the snooze of the bundle, so a pending update shows up again.
	static func cancel(_ bundleIdentifier: String) {
		lock.lock()
		guard var values = self.stored(), values.removeValue(forKey: bundleIdentifier) != nil else {
			lock.unlock()
			return
		}
		self.write(values)
		lock.unlock()
		NotificationCenter.default.post(name: .snoozedUpdatesDidChange, object: nil)
	}

	/// Removes the snoozes that have expired.
	static func pruneExpired(now: Date = Date()) {
		lock.lock()
		guard let values = self.stored() else {
			lock.unlock()
			return
		}
		let active = values.filter { Date(timeIntervalSinceReferenceDate: $0.value) > now }
		guard active.count != values.count else {
			lock.unlock()
			return
		}
		self.write(active)
		lock.unlock()
		NotificationCenter.default.post(name: .snoozedUpdatesDidChange, object: nil)
	}

	/// The stored snoozes, empty if there are none, or `nil` if the stored value has an unexpected type.
	///
	/// Must be called with the lock held. `UserDefaults` hands out the same object as long as the value is unchanged,
	/// so one identity check tells whether the parsed copy is still valid.
	private static func stored() -> [String: Double]? {
		let current = defaults.object(forKey: SnoozedUpdatesKey) as AnyObject?
		if let parsed, current === raw { return parsed }

		guard let current else {
			raw = nil
			parsed = [:]
			return [:]
		}

		guard let values = current as? [String: Double] else {
			// Unreadable data is never cached, so a repaired value is noticed immediately.
			raw = nil
			parsed = nil
			return nil
		}

		raw = current
		parsed = values
		return values
	}

	/// Must be called with the lock held.
	private static func write(_ values: [String: Double]) {
		defaults.set(values, forKey: SnoozedUpdatesKey)
		raw = defaults.object(forKey: SnoozedUpdatesKey) as AnyObject?
		parsed = values
	}

}

/// Brings snoozed updates back when their time is up.
///
/// Keeps one timer armed for the earliest expiry and checks again after the Mac woke up, as timers can be
/// late across sleep. When a snooze ends it is pruned, which posts `.snoozedUpdatesDidChange`.
final class SnoozeExpiryWatcher {

	/// Called whenever snoozes changed or expired, on an arbitrary thread.
	private let onChange: () -> Void

	private var timer: DispatchSourceTimer?
	private var observers = [(center: NotificationCenter, token: NSObjectProtocol)]()

	init(onChange: @escaping () -> Void) {
		self.onChange = onChange

		let center = NotificationCenter.default
		let changed = center.addObserver(forName: .snoozedUpdatesDidChange, object: nil, queue: nil) { [weak self] _ in
			self?.onChange()
			self?.rearm()
		}
		let workspace = NSWorkspace.shared.notificationCenter
		let woke = workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
			self?.expire()
		}
		self.observers = [(center, changed), (workspace, woke)]
		self.rearm()
	}

	deinit {
		self.observers.forEach { $0.center.removeObserver($0.token) }
		self.timer?.cancel()
	}

	/// Arms the timer for the earliest snooze that is still active.
	func rearm() {
		DispatchQueue.main.async { [weak self] in
			guard let self else { return }
			self.timer?.cancel()
			self.timer = nil
			guard let earliest = SnoozedUpdates.all().values.min() else { return }

			let timer = DispatchSource.makeTimerSource(queue: .main)
			// A little after the date, so the snooze has really passed when the timer fires.
			timer.schedule(wallDeadline: .now() + max(earliest.timeIntervalSinceNow, 0) + 0.05)
			timer.setEventHandler { [weak self] in self?.expire() }
			timer.activate()
			self.timer = timer
		}
	}

	/// Removes expired snoozes and arms the timer for the next one.
	private func expire() {
		SnoozedUpdates.pruneExpired()
		self.onChange()
		self.rearm()
	}

}
