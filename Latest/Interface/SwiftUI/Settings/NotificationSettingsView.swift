//
//  NotificationSettingsView.swift
//  Latest
//

import SwiftUI
import UserNotifications

/// What Tidemark notifies about, and when it keeps quiet.
struct NotificationSettingsView: View {
	@State private var checksAutomatically = false
	@State private var notifies = false
	@State private var quietHoursOn = false
	@State private var quietStart = 22
	@State private var quietEnd = 8
	@State private var weeklySummaryOn = false
	@State private var summaryWeekday = 2
	@State private var summaryHour = 10
	@State private var status: UNAuthorizationStatus?

	var body: some View {
		Form {
			Section {
				Toggle(NSLocalizedString("NotifyAboutUpdates", value: "Notify me when updates are available", comment: "Settings checkbox for update notifications."), isOn: self.permissionBinding(self.$notifies) { AutomationSettings.notifyAboutUpdates = $0 })
					.disabled(!self.checksAutomatically)
				if self.notifies || self.weeklySummaryOn, let status = self.status, let text = Self.text(for: status) {
					LabeledContent {
						if status == .denied {
							Button(NSLocalizedString("OpenNotificationSettings", value: "Open Settings", comment: "Button opening macOS notification settings.")) { self.openNotificationSettings() }
								.buttonStyle(.quiet)
						}
					} label: {
						Text(text).foregroundStyle(status == .denied ? .warningText : .secondaryText)
					}
				}
			} footer: {
				if !self.checksAutomatically {
					SettingsNote(NSLocalizedString("NotifyNeedsChecks", value: "Automatic update checks are off. Turn them on in Automation first.", comment: "Explanation below the setting for update notifications, which cannot be used while automatic update checks are off. Automation is the name of a settings tab."))
				}
			}
			Section {
				Toggle(NSLocalizedString("QuietHours", value: "Quiet hours", comment: "Settings checkbox for the time range without notifications."), isOn: self.permissionBinding(self.$quietHoursOn) { AutomationSettings.quietHoursEnabled = $0 })
				if self.quietHoursOn {
					self.hourPicker(NSLocalizedString("QuietHoursFrom", value: "From", comment: "Label before the hour quiet hours begin."), hour: self.binding(self.$quietStart) { AutomationSettings.quietHoursStart = $0 })
					self.hourPicker(NSLocalizedString("QuietHoursTo", value: "To", comment: "Label before the hour quiet hours end."), hour: self.binding(self.$quietEnd) { AutomationSettings.quietHoursEnd = $0 })
				}
			} footer: {
				SettingsNote(NSLocalizedString("QuietHoursNote", value: "Notifications that arrive during quiet hours are sent as one notification when they end.", comment: "Explanation below the quiet hours setting."))
			}
			Section {
				Toggle(NSLocalizedString("WeeklySummary", value: "Weekly summary", comment: "Settings checkbox for the weekly notification."), isOn: self.permissionBinding(self.$weeklySummaryOn) { AutomationSettings.weeklySummaryEnabled = $0 })
				if self.weeklySummaryOn {
					Picker(NSLocalizedString("WeeklySummaryDay", value: "Day", comment: "Label before the weekday of the weekly summary."), selection: self.binding(self.$summaryWeekday) { AutomationSettings.weeklySummaryWeekday = $0 }) {
						ForEach(self.orderedWeekdays, id: \.self) { weekday in Text(Calendar.current.weekdaySymbols[weekday - 1]).tag(weekday) }
					}
					self.hourPicker(NSLocalizedString("WeeklySummaryTime", value: "Time", comment: "Label before the hour of the weekly summary."), hour: self.binding(self.$summaryHour) { AutomationSettings.weeklySummaryHour = $0 })
				}
			} footer: {
				SettingsNote(NSLocalizedString("WeeklySummaryNote", value: "A notification listing the updates still waiting, once a week.", comment: "Explanation below the weekly summary setting."))
			}
		}
		.formStyle(.grouped)
		.onAppear {
			self.reload()
			self.refreshStatus()
		}
		// The menu bar and other windows change these settings too.
		.onReceive(NotificationCenter.default.publisher(for: .automationSettingsDidChange).receive(on: RunLoop.main)) { _ in self.reload() }
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).receive(on: RunLoop.main)) { _ in
			self.reload()
			self.refreshStatus()
		}
		.onReceive(NotificationCenter.default.publisher(for: .notificationAuthorizationStatusDidChange).receive(on: RunLoop.main)) { _ in self.refreshStatus() }
	}

	private func hourPicker(_ title: String, hour: Binding<Int>) -> some View {
		Picker(title, selection: hour) {
			ForEach(0..<24, id: \.self) { hour in Text(self.hourTitle(for: hour)).tag(hour) }
		}
	}

	/// A binding that also stores what the user chose.
	private func binding<Value>(_ state: Binding<Value>, store: @escaping (Value) -> Void) -> Binding<Value> {
		Binding(get: { state.wrappedValue }, set: { value in
			state.wrappedValue = value
			store(value)
		})
	}

	/// The same for a switch that needs the permission to notify once it is on.
	private func permissionBinding(_ state: Binding<Bool>, store: @escaping (Bool) -> Void) -> Binding<Bool> {
		self.binding(state) { value in
			store(value)
			if value { UpdateNotifier.shared.requestAuthorizationIfNeeded() }
		}
	}

	/// The weekdays, starting with the first day of the week in the user's calendar.
	private var orderedWeekdays: [Int] {
		let first = Calendar.current.firstWeekday
		return (0..<7).map { (first - 1 + $0) % 7 + 1 }
	}

	/// A localized time such as 22:00 or 10 PM for the hour.
	private func hourTitle(for hour: Int) -> String {
		let calendar = Calendar.current
		let formatter = DateFormatter()
		formatter.calendar = calendar
		formatter.setLocalizedDateFormatFromTemplate("jm")
		let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
		return formatter.string(from: date)
	}

	private func reload() {
		self.checksAutomatically = AutomationSettings.automaticallyChecksForUpdates
		self.notifies = AutomationSettings.notifyAboutUpdates
		self.quietHoursOn = AutomationSettings.quietHoursEnabled
		self.quietStart = AutomationSettings.quietHoursStart
		self.quietEnd = AutomationSettings.quietHoursEnd
		self.weeklySummaryOn = AutomationSettings.weeklySummaryEnabled
		self.summaryWeekday = AutomationSettings.weeklySummaryWeekday
		self.summaryHour = AutomationSettings.weeklySummaryHour
	}

	private func refreshStatus() {
		UNUserNotificationCenter.current().getNotificationSettings { settings in
			let status = settings.authorizationStatus
			DispatchQueue.main.async { self.status = status }
		}
	}

	private func openNotificationSettings() {
		guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
		NSWorkspace.shared.open(url)
	}

	/// What the user should know about the permission. `nil` if everything is as expected.
	static func text(for status: UNAuthorizationStatus) -> String? {
		switch status {
		case .denied:
			NSLocalizedString("NotificationsDeniedStatus", value: "Notifications are blocked", comment: "Notification permission status in settings.")
		case .notDetermined:
			NSLocalizedString("NotificationsNotDeterminedStatus", value: "Permission has not been requested", comment: "Notification permission status in settings.")
		case .provisional:
			NSLocalizedString("NotificationsProvisionalStatus", value: "Notifications are delivered quietly", comment: "Notification permission status in settings.")
		case .authorized, .ephemeral:
			nil
		@unknown default:
			nil
		}
	}
}

/// The explanation below a group of settings.
struct SettingsNote: View {
	private let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(self.text)
			.font(.system(size: 11))
			.foregroundStyle(.secondaryText)
			.fixedSize(horizontal: false, vertical: true)
	}
}
