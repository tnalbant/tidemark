//
//  AutomationSettingsView.swift
//  Latest
//

import SwiftUI
import Combine

struct AutomationSettingsView: View {
	@State private var checksAutomatically = false
	@State private var interval = 24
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
				LabeledContent {
					Button(self.isChecking
						? NSLocalizedString("CheckingNowAction", value: "Checking…", comment: "Button title while an update check is running.")
						: NSLocalizedString("CheckNowAction", value: "Check Now", comment: "Settings button that starts an update check immediately.")) { self.checkNow() }
						.buttonStyle(.quiet)
						.disabled(self.isChecking)
				} label: {
					Text(self.lastCheckText)
					Text(self.nextCheckText)
				}
			} header: {
				Text(NSLocalizedString("BackgroundChecksSection", value: "Background Checks", comment: "Settings section title."))
			} footer: {
				SettingsNote(NSLocalizedString("BackgroundChecksNote", value: "Checks run while Tidemark is open. Closing the window keeps it running in the menu bar.", comment: "Explanation below the automatic update check setting."))
			}
			Section {
				Picker(NSLocalizedString("AutoInstallModePicker", value: "Install updates automatically", comment: "Label of the settings popup choosing which apps Tidemark updates by itself."), selection: self.autoInstallModeBinding) {
					Text(NSLocalizedString("AutoInstallModeOff", value: "Off", comment: "Automatic install scope: no app.")).tag(AutoInstallSettings.Mode.off)
					Text(NSLocalizedString("AutoInstallModeChosen", value: "Chosen Apps", comment: "Automatic install scope: only the apps switched on in their details.")).tag(AutoInstallSettings.Mode.chosen)
					Text(NSLocalizedString("AutoInstallModeAll", value: "All Eligible Apps", comment: "Automatic install scope: every app updated through Sparkle, Homebrew or GitHub.")).tag(AutoInstallSettings.Mode.all)
				}
				if !self.checksAutomatically && self.autoInstallMode != .off {
					Text(NSLocalizedString("AutoInstallNeedsChecks", value: "Turn on automatic update checks in Settings for this to work.", comment: "Added below the automatic install toggle when automatic update checks are off."))
						.font(.system(size: 12))
						.foregroundStyle(.warningText)
				}
			} header: {
				Text(NSLocalizedString("AutoInstallSection", value: "Automatic Installs", comment: "Settings section title."))
			} footer: {
				VStack(alignment: .leading, spacing: 4) {
					SettingsNote(self.autoInstallText)
					if self.autoInstallMode != .off {
						SettingsNote(NSLocalizedString("AutoInstallNote", value: "Only when the developer's signature matches the installed app and a backup was made. Not during quiet hours or while the app is open.", comment: "Explanation below the automatic install toggle."))
					}
				}
			}
			Section {
				LabeledContent(AppStoreAutoUpdate.title) {
					HStack(spacing: 10) {
						Text(AppStoreAutoUpdate.valueText(for: self.appStoreState))
							.foregroundStyle(self.appStoreState == .on ? .secondaryText : .warningText)
						if AppStoreAutoUpdate.offersToOpenAppStore(for: self.appStoreState, isManaged: self.appStoreIsManaged) {
							Button(AppStoreAutoUpdate.openAppStoreTitle) { AppStoreAutoUpdate.openAppStore() }
								.buttonStyle(.quiet)
						}
					}
				}
			} header: {
				Text(NSLocalizedString("AppStoreSection", value: "Mac App Store", comment: "Settings section title."))
			} footer: {
				VStack(alignment: .leading, spacing: 4) {
					SettingsNote(AppStoreAutoUpdate.noteText(for: self.appStoreState, isManaged: self.appStoreIsManaged))
					SettingsNote(NSLocalizedString("AppStoreSectionNote", value: "Tidemark checks App Store apps for updates, but the App Store installs them.", comment: "Explanation below the Mac App Store settings section."))
				}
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

	// MARK: - State

	private func reloadState() {
		self.reloadSettings()
		self.refreshScanStatus()
	}

	/// Reads the stored settings again.
	private func reloadSettings() {
		self.checksAutomatically = AutomationSettings.automaticallyChecksForUpdates
		self.interval = AutomationSettings.checkIntervalHours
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
}
