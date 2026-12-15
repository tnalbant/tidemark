//
//  AutomationSettingsView.swift
//  Latest
//

import SwiftUI
import Combine
import ServiceManagement
import UserNotifications

struct AutomationSettingsView: View {
	@State private var checksAutomatically = false
	@State private var interval = 24
	@State private var notifies = false
	@State private var quietHoursOn = false
	@State private var quietStart = 22
	@State private var quietEnd = 8
	@State private var weeklySummaryOn = false
	@State private var summaryWeekday = 2
	@State private var summaryHour = 10
	@State private var showsInMenuBar = false
	@State private var opensAtLogin = false
	@State private var notificationStatus: UNAuthorizationStatus?
	@State private var lastCheckText = ""
	@State private var nextCheckText = ""
	@State private var isChecking = false
	/// Bumped when automatic installs change, so the count in the footer is read again.
	@State private var autoInstallRevision = 0
	@State private var autoInstallMode = AutoInstallSettings.Mode.off
	@State private var confirmsAllMode = false
	@State private var appStoreState = AppStoreAutoUpdate.State.unknown
	@State private var appStoreIsManaged = false

	private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

	var body: some View {
		Form {
			Section {
				Toggle(NSLocalizedString("AutomaticallyCheckForUpdates", value: "Check for updates automatically", comment: "Settings checkbox for automatic update checks."), isOn: self.automaticBinding)
				Picker(NSLocalizedString("CheckEvery", value: "Check every", comment: "Label before the automatic check interval popup."), selection: self.intervalBinding) {
					ForEach(AutomationSettings.availableCheckIntervals, id: \.self) { hours in
						Text(self.intervalTitle(for: hours)).tag(hours)
					}
				}
				.disabled(!self.checksAutomatically)
				Toggle(NSLocalizedString("NotifyAboutUpdates", value: "Notify me when updates are available", comment: "Settings checkbox for update notifications."), isOn: self.notifyBinding)
					.disabled(!self.checksAutomatically)
				if let status = self.notificationStatus {
					HStack {
						Text(self.text(for: status))
							.font(.caption)
							.foregroundStyle(status == .denied ? .orange : .secondary)
						Spacer()
						if status == .denied {
							Button(NSLocalizedString("OpenNotificationSettings", value: "Open Settings", comment: "Button opening macOS notification settings.")) { self.openNotificationSettings() }
								.controlSize(.small)
						}
					}
				}
			} header: {
				Text(NSLocalizedString("BackgroundChecksSection", value: "Background Checks", comment: "Settings section title."))
			} footer: {
				VStack(alignment: .leading, spacing: 4) {
					self.note(NSLocalizedString("BackgroundChecksNote", value: "Checks run while Tidemark is open. Closing the window keeps it running in the menu bar.", comment: "Explanation below the automatic update check setting."))
				}
			}
			Section {
				Picker(NSLocalizedString("AutoInstallModePicker", value: "Install updates automatically", comment: "Label of the settings popup choosing which apps Tidemark updates by itself."), selection: self.autoInstallModeBinding) {
					Text(NSLocalizedString("AutoInstallModeOff", value: "Off", comment: "Automatic install scope: no app.")).tag(AutoInstallSettings.Mode.off)
					Text(NSLocalizedString("AutoInstallModeChosen", value: "Chosen Apps", comment: "Automatic install scope: only the apps switched on in their details.")).tag(AutoInstallSettings.Mode.chosen)
					Text(NSLocalizedString("AutoInstallModeAll", value: "All Eligible Apps", comment: "Automatic install scope: every app updated through Sparkle, Homebrew or GitHub.")).tag(AutoInstallSettings.Mode.all)
				}
				if !self.checksAutomatically && self.autoInstallMode != .off {
					Text(NSLocalizedString("AutoInstallNeedsChecks", value: "Turn on automatic update checks in Settings for this to work.", comment: "Added below the automatic install toggle when automatic update checks are off."))
						.font(.caption)
						.foregroundStyle(Color(nsColor: Theme.Color.warningText))
				}
			} header: {
				Text(NSLocalizedString("AutoInstallSection", value: "Automatic Installs", comment: "Settings section title."))
			} footer: {
				VStack(alignment: .leading, spacing: 4) {
					self.note(self.autoInstallText)
					if self.autoInstallMode != .off {
						self.note(NSLocalizedString("AutoInstallNote", value: "Only when the developer's signature matches the installed app and a backup was made. Not during quiet hours or while the app is open.", comment: "Explanation below the automatic install toggle."))
					}
				}
			}
			Section {
				Toggle(NSLocalizedString("QuietHours", value: "Quiet hours", comment: "Settings checkbox for the time range without notifications."), isOn: self.quietHoursBinding)
				Picker(NSLocalizedString("QuietHoursFrom", value: "From", comment: "Label before the hour quiet hours begin."), selection: self.quietStartBinding) {
					ForEach(0..<24, id: \.self) { hour in Text(self.hourTitle(for: hour)).tag(hour) }
				}
				.disabled(!self.quietHoursOn)
				Picker(NSLocalizedString("QuietHoursTo", value: "To", comment: "Label before the hour quiet hours end."), selection: self.quietEndBinding) {
					ForEach(0..<24, id: \.self) { hour in Text(self.hourTitle(for: hour)).tag(hour) }
				}
				.disabled(!self.quietHoursOn)
				Toggle(NSLocalizedString("WeeklySummary", value: "Weekly summary", comment: "Settings checkbox for the weekly notification."), isOn: self.weeklySummaryBinding)
				Picker(NSLocalizedString("WeeklySummaryDay", value: "Day", comment: "Label before the weekday of the weekly summary."), selection: self.summaryWeekdayBinding) {
					ForEach(self.orderedWeekdays, id: \.self) { weekday in Text(Calendar.current.weekdaySymbols[weekday - 1]).tag(weekday) }
				}
				.disabled(!self.weeklySummaryOn)
				Picker(NSLocalizedString("WeeklySummaryTime", value: "Time", comment: "Label before the hour of the weekly summary."), selection: self.summaryHourBinding) {
					ForEach(0..<24, id: \.self) { hour in Text(self.hourTitle(for: hour)).tag(hour) }
				}
				.disabled(!self.weeklySummaryOn)
			} header: {
				Text(NSLocalizedString("QuietAndSummarySection", value: "Quiet Hours and Summary", comment: "Settings section title."))
			} footer: {
				VStack(alignment: .leading, spacing: 4) {
					self.note(NSLocalizedString("QuietHoursNote", value: "Notifications that arrive during quiet hours are sent as one notification when they end.", comment: "Explanation below the quiet hours setting."))
					self.note(NSLocalizedString("WeeklySummaryNote", value: "A notification listing the updates still waiting, once a week.", comment: "Explanation below the weekly summary setting."))
				}
			}
			Section {
				LabeledContent(AppStoreAutoUpdate.title) {
					Text(AppStoreAutoUpdate.valueText(for: self.appStoreState))
						.foregroundStyle(self.appStoreState == .on ? .secondary : Color(nsColor: Theme.Color.warningText))
				}
				HStack {
					if AppStoreAutoUpdate.offersToOpenAppStore(for: self.appStoreState, isManaged: self.appStoreIsManaged) {
						Button(AppStoreAutoUpdate.openAppStoreTitle) { AppStoreAutoUpdate.openAppStore() }
					}
					Button(NSLocalizedString("AppStoreShowUpdatesAction", value: "Show Updates in App Store", comment: "Settings button opening the App Store's updates page.")) { AppStoreAutoUpdate.openUpdatesPage() }
				}
			} header: {
				Text(NSLocalizedString("AppStoreSection", value: "Mac App Store", comment: "Settings section title."))
			} footer: {
				VStack(alignment: .leading, spacing: 4) {
					self.note(AppStoreAutoUpdate.noteText(for: self.appStoreState, isManaged: self.appStoreIsManaged))
					self.note(NSLocalizedString("AppStoreSectionNote", value: "Tidemark checks App Store apps for updates, but the App Store installs them.", comment: "Explanation below the Mac App Store settings section."))
				}
			}
			Section {
				Toggle(NSLocalizedString("ShowInMenuBar", value: "Show Tidemark in the menu bar", comment: "Settings checkbox for the menu bar item."), isOn: self.menuBarBinding)
			} header: {
				Text(NSLocalizedString("MenuBarSection", value: "Menu Bar", comment: "Settings section title."))
			} footer: {
				self.note(NSLocalizedString("MenuBarNote", value: "The menu bar item shows the number of available updates and stays available after the window is closed.", comment: "Explanation below the menu bar setting."))
			}
			Section(NSLocalizedString("StartupSection", value: "Startup", comment: "Settings section title.")) {
				Toggle(NSLocalizedString("OpenAtLogin", value: "Open Tidemark at login", comment: "Settings checkbox for the login item."), isOn: self.loginBinding)
			}
			Section(NSLocalizedString("StatusSection", value: "Status", comment: "Settings section title.")) {
				Text(self.lastCheckText).foregroundStyle(.secondary)
				Text(self.nextCheckText).foregroundStyle(.secondary)
				Button(self.isChecking
					? NSLocalizedString("CheckingNowAction", value: "Checking…", comment: "Button title while an update check is running.")
					: NSLocalizedString("CheckNowAction", value: "Check Now", comment: "Settings button that starts an update check immediately.")) { self.checkNow() }
					.disabled(self.isChecking)
			}
		}
		.formStyle(.grouped)
		.onAppear { self.reloadState() }
		.onReceive(self.timer) { _ in self.refreshScanStatus() }
		.onReceive(self.publisher(.updateCheckDidStart)) { _ in self.refreshScanStatus() }
		.onReceive(self.publisher(.updateCheckDidFinish)) { _ in self.refreshScanStatus() }
		.onReceive(self.publisher(.autoInstallSettingsDidChange)) { _ in
			self.autoInstallRevision += 1
			self.autoInstallMode = AutoInstallSettings.mode
		}
		.alert(NSLocalizedString("AutoInstallAllConfirmTitle", value: "Update all eligible apps automatically?", comment: "Title of the alert confirming that every eligible app is updated automatically."), isPresented: self.$confirmsAllMode) {
			Button(NSLocalizedString("AutoInstallAllConfirmAction", value: "Turn On", comment: "Button confirming that every eligible app is updated automatically.")) {
				self.autoInstallMode = .all
				AutoInstallSettings.mode = .all
			}
			Button(NSLocalizedString("CancelAction", comment: ""), role: .cancel) {}
		} message: {
			Text(NSLocalizedString("AutoInstallAllConfirmMessage", value: "Apps updated through Sparkle, Homebrew or GitHub will be updated without asking, including updates already waiting. Each update needs a matching developer signature and a backup, and waits while the app is open or during quiet hours. You can leave an app out in its details.", comment: "Message of the alert confirming that every eligible app is updated automatically."))
		}
		.onReceive(self.publisher(.automationSettingsDidChange)) { _ in
			// The menu bar and other windows change these settings too.
			self.reloadSettings()
			self.refreshScanStatus()
		}
		.onReceive(self.publisher(NSApplication.didBecomeActiveNotification)) { _ in self.reloadSettings() }
		.onReceive(self.publisher(.notificationAuthorizationStatusDidChange)) { _ in self.refreshNotificationStatus() }
	}

	private func publisher(_ name: Notification.Name) -> some Publisher<Notification, Never> {
		NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main)
	}

	/// Which apps are updated automatically.
	private var autoInstallText: String {
		_ = self.autoInstallRevision
		switch self.autoInstallMode {
		case .off:
			return NSLocalizedString("AutoInstallModeOffText", value: "Tidemark installs no update by itself.", comment: "Settings note when automatic installs are off.")
		case .chosen:
			let count = AutoInstallSettings.chosenCount
			if count == 0 {
				return NSLocalizedString("AutoInstallModeChosenNone", value: "No app is chosen yet. Turn on “Install updates automatically” in an app's details.", comment: "Settings note when automatic installs are limited to chosen apps and none is chosen.")
			}
			return String(format: NSLocalizedString("AutoInstallModeChosenCount", value: "%d chosen apps are updated automatically. Choose them in their details.", comment: "Settings note. The placeholder is the number of apps chosen for automatic installs."), count)
		case .all:
			let count = AutoInstallSettings.excludedCount
			if count == 0 {
				return NSLocalizedString("AutoInstallModeAllText", value: "Every app updated through Sparkle, Homebrew or GitHub is updated automatically. Leave an app out in its details.", comment: "Settings note when every eligible app is updated automatically.")
			}
			return String(format: NSLocalizedString("AutoInstallModeAllExcluded", value: "Every app updated through Sparkle, Homebrew or GitHub is updated automatically, except %d left out in their details.", comment: "Settings note. The placeholder is the number of apps left out of automatic installs."), count)
		}
	}

	private var autoInstallModeBinding: Binding<AutoInstallSettings.Mode> {
		Binding(get: { self.autoInstallMode }, set: { value in
			// Updating every app starts installing what is already waiting, so it is confirmed first.
			if value == .all && self.autoInstallMode != .all {
				self.confirmsAllMode = true
				return
			}
			self.autoInstallMode = value
			AutoInstallSettings.mode = value
		})
	}

	private func note(_ text: String) -> some View {
		Text(text).font(.caption).foregroundStyle(.secondary)
	}

	// MARK: - Settings

	private var automaticBinding: Binding<Bool> {
		Binding(get: { self.checksAutomatically }, set: { value in
			self.checksAutomatically = value
			AutomationSettings.automaticallyChecksForUpdates = value
			if value {
				UpdateNotifier.shared.requestAuthorizationIfNeeded()
			}
		})
	}

	private var intervalBinding: Binding<Int> {
		Binding(get: { self.interval }, set: { value in
			self.interval = value
			AutomationSettings.checkIntervalHours = value
		})
	}

	private var notifyBinding: Binding<Bool> {
		Binding(get: { self.notifies }, set: { value in
			self.notifies = value
			AutomationSettings.notifyAboutUpdates = value
			if value {
				UpdateNotifier.shared.requestAuthorizationIfNeeded()
			}
		})
	}

	private var quietHoursBinding: Binding<Bool> {
		Binding(get: { self.quietHoursOn }, set: { value in
			self.quietHoursOn = value
			AutomationSettings.quietHoursEnabled = value
			if value {
				UpdateNotifier.shared.requestAuthorizationIfNeeded()
			}
		})
	}

	private var quietStartBinding: Binding<Int> {
		Binding(get: { self.quietStart }, set: { value in
			self.quietStart = value
			AutomationSettings.quietHoursStart = value
		})
	}

	private var quietEndBinding: Binding<Int> {
		Binding(get: { self.quietEnd }, set: { value in
			self.quietEnd = value
			AutomationSettings.quietHoursEnd = value
		})
	}

	private var weeklySummaryBinding: Binding<Bool> {
		Binding(get: { self.weeklySummaryOn }, set: { value in
			self.weeklySummaryOn = value
			AutomationSettings.weeklySummaryEnabled = value
			if value {
				UpdateNotifier.shared.requestAuthorizationIfNeeded()
			}
		})
	}

	private var summaryWeekdayBinding: Binding<Int> {
		Binding(get: { self.summaryWeekday }, set: { value in
			self.summaryWeekday = value
			AutomationSettings.weeklySummaryWeekday = value
		})
	}

	private var summaryHourBinding: Binding<Int> {
		Binding(get: { self.summaryHour }, set: { value in
			self.summaryHour = value
			AutomationSettings.weeklySummaryHour = value
		})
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

	private var menuBarBinding: Binding<Bool> {
		Binding(get: { self.showsInMenuBar }, set: { value in
			self.showsInMenuBar = value
			AutomationSettings.showInMenuBar = value
		})
	}

	private var loginBinding: Binding<Bool> {
		Binding(get: { self.opensAtLogin }, set: { self.setOpensAtLogin($0) })
	}

	private func setOpensAtLogin(_ value: Bool) {
		let service = SMAppService.mainApp
		do {
			if value {
				try service.register()
			} else {
				try service.unregister()
			}
		} catch {
			self.opensAtLogin = service.status == .enabled
			self.presentLoginItemError(error)
			return
		}
		self.opensAtLogin = value
		if service.status == .requiresApproval {
			self.presentApprovalNotice()
		}
	}

	// MARK: - State

	private func reloadState() {
		self.reloadSettings()
		self.refreshNotificationStatus()
		self.refreshScanStatus()
	}

	/// Reads the stored settings again; the login item can also change in System Settings.
	private func reloadSettings() {
		self.checksAutomatically = AutomationSettings.automaticallyChecksForUpdates
		self.interval = AutomationSettings.checkIntervalHours
		self.notifies = AutomationSettings.notifyAboutUpdates
		self.quietHoursOn = AutomationSettings.quietHoursEnabled
		self.quietStart = AutomationSettings.quietHoursStart
		self.quietEnd = AutomationSettings.quietHoursEnd
		self.weeklySummaryOn = AutomationSettings.weeklySummaryEnabled
		self.summaryWeekday = AutomationSettings.weeklySummaryWeekday
		self.summaryHour = AutomationSettings.weeklySummaryHour
		self.showsInMenuBar = AutomationSettings.showInMenuBar
		self.opensAtLogin = SMAppService.mainApp.status == .enabled
		self.autoInstallMode = AutoInstallSettings.mode
		// Turned on in the App Store, which is read again when Tidemark becomes active.
		self.appStoreState = AppStoreAutoUpdate.state
		self.appStoreIsManaged = AppStoreAutoUpdate.isManaged
	}

	private func refreshScanStatus() {
		let coordinator = UpdateCheckCoordinator.shared
		let isChecking = coordinator.isChecking
		let lastCheck = AutomationSettings.lastCheckDate
		if isChecking {
			self.lastCheckText = NSLocalizedString("CheckingForUpdatesStatus", value: "Checking for updates…", comment: "Update check in progress.")
		} else if let outcome = coordinator.lastOutcome, outcome.isFailed {
			self.lastCheckText = NSLocalizedString("ScanFailedStatus", value: "Update check failed", comment: "Settings status when no app could be checked successfully.")
		} else if let outcome = coordinator.lastOutcome, outcome.isPartial {
			self.lastCheckText = String.localizedStringWithFormat(NSLocalizedString("ScanPartialStatus", value: "%d apps could not be checked", comment: "Settings status for a partial update check. The placeholder is the number of failed apps."), outcome.failedAppCount)
		} else if let lastCheck {
			self.lastCheckText = ScanStatusFormatter.lastCheckedText(for: lastCheck)
		} else {
			self.lastCheckText = NSLocalizedString("NoUpdateChecksYet", value: "No update check has run yet", comment: "Status shown before the first update check.")
		}
		self.nextCheckText = ScanStatusFormatter.nextCheckText(lastCheck: lastCheck, interval: AutomationSettings.checkInterval, isChecking: isChecking)
		self.isChecking = isChecking
	}

	private func checkNow() {
		guard !UpdateCheckCoordinator.shared.isChecking else { return }
		UpdateCheckCoordinator.shared.run()
		self.refreshScanStatus()
	}

	private func refreshNotificationStatus() {
		UNUserNotificationCenter.current().getNotificationSettings { settings in
			let status = settings.authorizationStatus
			DispatchQueue.main.async { self.notificationStatus = status }
		}
	}

	private func openNotificationSettings() {
		guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
		NSWorkspace.shared.open(url)
	}

	private func text(for status: UNAuthorizationStatus) -> String {
		switch status {
		case .authorized, .ephemeral:
			NSLocalizedString("NotificationsAllowedStatus", value: "System notifications are allowed", comment: "Notification permission status in settings.")
		case .denied:
			NSLocalizedString("NotificationsDeniedStatus", value: "Notifications are blocked", comment: "Notification permission status in settings.")
		case .notDetermined:
			NSLocalizedString("NotificationsNotDeterminedStatus", value: "Permission has not been requested", comment: "Notification permission status in settings.")
		case .provisional:
			NSLocalizedString("NotificationsProvisionalStatus", value: "Notifications are delivered quietly", comment: "Notification permission status in settings.")
		@unknown default:
			""
		}
	}

	private func intervalTitle(for hours: Int) -> String {
		switch hours {
		case 1:
			return NSLocalizedString("CheckIntervalHourly", value: "Every hour", comment: "Automatic check interval.")
		case 6:
			return NSLocalizedString("CheckIntervalSixHours", value: "Every 6 hours", comment: "Automatic check interval.")
		case 12:
			return NSLocalizedString("CheckIntervalTwelveHours", value: "Every 12 hours", comment: "Automatic check interval.")
		case 24:
			return NSLocalizedString("CheckIntervalDaily", value: "Every day", comment: "Automatic check interval.")
		case 168:
			return NSLocalizedString("CheckIntervalWeekly", value: "Every week", comment: "Automatic check interval.")
		default:
			return String(format: NSLocalizedString("CheckIntervalHours", value: "Every %d hours", comment: "Automatic check interval. The placeholder is the number of hours."), hours)
		}
	}

	private func presentLoginItemError(_ error: Error) {
		let alert = NSAlert()
		alert.messageText = NSLocalizedString("LoginItemErrorTitle", value: "Could not change the login item", comment: "Alert title when registering or unregistering the login item fails.")
		alert.informativeText = error.localizedDescription
		alert.alertStyle = .warning
		alert.runModal()
	}

	private func presentApprovalNotice() {
		let alert = NSAlert()
		alert.messageText = NSLocalizedString("LoginItemApprovalTitle", value: "Approval required", comment: "Alert title when macOS requires approval for the login item.")
		alert.informativeText = NSLocalizedString("LoginItemApprovalMessage", value: "Allow Tidemark in System Settings › General › Login Items to open it at login.", comment: "Alert message explaining how to approve the login item.")
		alert.addButton(withTitle: NSLocalizedString("OpenSystemSettings", value: "Open System Settings", comment: "Button opening the login items settings."))
		alert.addButton(withTitle: NSLocalizedString("Later", value: "Later", comment: "Button dismissing the login item approval alert."))

		if alert.runModal() == .alertFirstButtonReturn {
			SMAppService.openSystemSettingsLoginItems()
		}
	}
}
