//
//  AutomationSettingsViewController.swift
//  Latest
//

import AppKit
import ServiceManagement
import UserNotifications

/// A top-left origin container, so scrollable settings content starts at its top edge.
private final class FlippedDocumentView: NSView {
	override var isFlipped: Bool { true }
}

/// Settings for background update checks, notifications and the menu bar item.
final class AutomationSettingsViewController: NSViewController {

	private let automaticCheckbox = NSButton(checkboxWithTitle: NSLocalizedString("AutomaticallyCheckForUpdates", value: "Check for updates automatically", comment: "Settings checkbox for automatic update checks."), target: nil, action: nil)
	private let intervalPopup = NSPopUpButton()
	private let notifyCheckbox = NSButton(checkboxWithTitle: NSLocalizedString("NotifyAboutUpdates", value: "Notify me when updates are available", comment: "Settings checkbox for update notifications."), target: nil, action: nil)
	private let notificationStatusLabel = NSTextField(labelWithString: "")
	private let notificationSettingsButton = NSButton(title: NSLocalizedString("OpenNotificationSettings", value: "Open Settings", comment: "Button opening macOS notification settings."), target: nil, action: nil)
	private var notificationStatusObserver: NSObjectProtocol?
	private let menuBarCheckbox = NSButton(checkboxWithTitle: NSLocalizedString("ShowInMenuBar", value: "Show Tidemark in the menu bar", comment: "Settings checkbox for the menu bar item."), target: nil, action: nil)
	private let loginCheckbox = NSButton(checkboxWithTitle: NSLocalizedString("OpenAtLogin", value: "Open Tidemark at login", comment: "Settings checkbox for the login item."), target: nil, action: nil)
	private let lastCheckLabel = NSTextField(labelWithString: "")
	private let nextCheckLabel = NSTextField(labelWithString: "")
	private let checkNowButton = NSButton(title: NSLocalizedString("CheckNowAction", value: "Check Now", comment: "Settings button that starts an update check immediately."), target: nil, action: nil)
	private var scanStatusObservers = [NSObjectProtocol]()
	private var statusTimer: Timer?


	// MARK: - View Lifecycle

	override func loadView() {
		let root = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 400))

		// The content lives in a scroll view so longer translations or a larger text size can never
		// push controls out of the fixed-size settings window. At the normal size everything fits
		// and no scroller is shown.
		let scrollView = NSScrollView()
		scrollView.translatesAutoresizingMaskIntoConstraints = false
		scrollView.drawsBackground = false
		scrollView.borderType = .noBorder
		scrollView.hasVerticalScroller = true
		scrollView.hasHorizontalScroller = false
		scrollView.autohidesScrollers = true
		root.addSubview(scrollView)

		let documentView = FlippedDocumentView()
		documentView.translatesAutoresizingMaskIntoConstraints = false
		scrollView.documentView = documentView

		let stack = NSStackView()
		stack.orientation = .vertical
		stack.alignment = .leading
		stack.spacing = Theme.Spacing.extraSmall
		stack.translatesAutoresizingMaskIntoConstraints = false
		documentView.addSubview(stack)

		let clipView = scrollView.contentView
		NSLayoutConstraint.activate([
			scrollView.topAnchor.constraint(equalTo: root.topAnchor),
			scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
			scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
			scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
			documentView.topAnchor.constraint(equalTo: clipView.topAnchor),
			documentView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
			documentView.trailingAnchor.constraint(equalTo: clipView.trailingAnchor),
			stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 16),
			stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 16),
			stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -16),
			stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -16)
		])

		stack.addArrangedSubview(sectionLabel(NSLocalizedString("BackgroundChecksSection", value: "Background Checks", comment: "Settings section title.")))
		stack.addArrangedSubview(automaticCheckbox)
		stack.addArrangedSubview(intervalRow())
		stack.addArrangedSubview(noteLabel(NSLocalizedString("BackgroundChecksNote", value: "Checks run while Tidemark is open. Closing the window keeps it running in the menu bar.", comment: "Explanation below the automatic update check setting.")))
		stack.addArrangedSubview(notifyCheckbox)
		stack.addArrangedSubview(notificationStatusRow())

		stack.addArrangedSubview(separator())
		stack.addArrangedSubview(sectionLabel(NSLocalizedString("MenuBarSection", value: "Menu Bar", comment: "Settings section title.")))
		stack.addArrangedSubview(menuBarCheckbox)
		stack.addArrangedSubview(noteLabel(NSLocalizedString("MenuBarNote", value: "The menu bar item shows the number of available updates and stays available after the window is closed.", comment: "Explanation below the menu bar setting.")))

		stack.addArrangedSubview(separator())
		stack.addArrangedSubview(sectionLabel(NSLocalizedString("StartupSection", value: "Startup", comment: "Settings section title.")))
		stack.addArrangedSubview(loginCheckbox)

		stack.addArrangedSubview(separator())
		stack.addArrangedSubview(sectionLabel(NSLocalizedString("StatusSection", value: "Status", comment: "Settings section title.")))
		stack.addArrangedSubview(lastCheckLabel)
		stack.addArrangedSubview(nextCheckLabel)
		stack.addArrangedSubview(checkNowButton)

		// Lay out against the fixed settings content size. The tab controller keeps the window
		// at this size for every tab, so switching tabs never makes the window jump.
		root.setFrameSize(NSSize(width: 440, height: 400))
		view = root
		root.layoutSubtreeIfNeeded()
	}

	override func viewDidLoad() {
		super.viewDidLoad()

		automaticCheckbox.target = self
		automaticCheckbox.action = #selector(toggleAutomaticChecks)
		notifyCheckbox.target = self
		notifyCheckbox.action = #selector(toggleNotifications)
		notificationSettingsButton.target = self
		notificationSettingsButton.action = #selector(openNotificationSettings)
		notificationStatusObserver = NotificationCenter.default.addObserver(forName: .notificationAuthorizationStatusDidChange, object: nil, queue: .main) { [weak self] _ in
			self?.refreshNotificationAuthorizationStatus()
		}
		menuBarCheckbox.target = self
		menuBarCheckbox.action = #selector(toggleMenuBar)
		loginCheckbox.target = self
		loginCheckbox.action = #selector(toggleLoginItem)

		lastCheckLabel.font = Theme.Font.caption()
		lastCheckLabel.textColor = .secondaryLabelColor
		nextCheckLabel.font = Theme.Font.caption()
		nextCheckLabel.textColor = .secondaryLabelColor
		checkNowButton.bezelStyle = .rounded
		checkNowButton.controlSize = .small
		checkNowButton.target = self
		checkNowButton.action = #selector(checkNow)

		let center = NotificationCenter.default
		scanStatusObservers.append(center.addObserver(forName: .updateCheckDidStart, object: nil, queue: .main) { [weak self] _ in
			self?.refreshScanStatus()
		})
		scanStatusObservers.append(center.addObserver(forName: .updateCheckDidFinish, object: nil, queue: .main) { [weak self] _ in
			self?.refreshScanStatus()
		})
		scanStatusObservers.append(center.addObserver(forName: .automationSettingsDidChange, object: nil, queue: .main) { [weak self] _ in
			self?.refreshScanStatus()
		})

		intervalPopup.target = self
		intervalPopup.action = #selector(changeInterval)
		for hours in AutomationSettings.availableCheckIntervals {
			intervalPopup.addItem(withTitle: intervalTitle(for: hours))
			intervalPopup.lastItem?.tag = hours
		}

		reloadState()
	}

	override func viewWillAppear() {
		super.viewWillAppear()
		reloadState()
	}

	override func viewDidAppear() {
		super.viewDidAppear()

		// Keep the relative "next check" text up to date while the tab is visible.
		statusTimer?.invalidate()
		let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
			self?.refreshScanStatus()
		}
		RunLoop.main.add(timer, forMode: .common)
		statusTimer = timer
	}

	override func viewDidDisappear() {
		super.viewDidDisappear()
		statusTimer?.invalidate()
		statusTimer = nil
	}

	deinit {
		statusTimer?.invalidate()
		if let notificationStatusObserver {
			NotificationCenter.default.removeObserver(notificationStatusObserver)
		}
		scanStatusObservers.forEach { NotificationCenter.default.removeObserver($0) }
	}

	private func reloadState() {
		automaticCheckbox.state = AutomationSettings.automaticallyChecksForUpdates ? .on : .off
		intervalPopup.selectItem(withTag: AutomationSettings.checkIntervalHours)
		intervalPopup.isEnabled = AutomationSettings.automaticallyChecksForUpdates
		notifyCheckbox.state = AutomationSettings.notifyAboutUpdates ? .on : .off
		notifyCheckbox.isEnabled = AutomationSettings.automaticallyChecksForUpdates
		menuBarCheckbox.state = AutomationSettings.showInMenuBar ? .on : .off
		loginCheckbox.state = SMAppService.mainApp.status == .enabled ? .on : .off
		refreshNotificationAuthorizationStatus()
		refreshScanStatus()
	}

	/// Updates the last/next check summary and the state of the check button.
	private func refreshScanStatus() {
		let isChecking = UpdateCheckCoordinator.shared.isChecking
		let lastCheck = AutomationSettings.lastCheckDate

		if isChecking {
			lastCheckLabel.stringValue = NSLocalizedString("CheckingForUpdatesStatus", value: "Checking for updates…", comment: "Update check in progress.")
		} else if let outcome = UpdateCheckCoordinator.shared.lastOutcome, outcome.isFailed {
			lastCheckLabel.stringValue = NSLocalizedString("ScanFailedStatus", value: "Update check failed", comment: "Settings status when no app could be checked successfully.")
		} else if let outcome = UpdateCheckCoordinator.shared.lastOutcome, outcome.isPartial {
			let format = NSLocalizedString("ScanPartialStatus", value: "%d apps could not be checked", comment: "Settings status for a partial update check. The placeholder is the number of failed apps.")
			lastCheckLabel.stringValue = String.localizedStringWithFormat(format, outcome.failedAppCount)
		} else if let lastCheck {
			lastCheckLabel.stringValue = ScanStatusFormatter.lastCheckedText(for: lastCheck)
		} else {
			lastCheckLabel.stringValue = NSLocalizedString("NoUpdateChecksYet", value: "No update check has run yet", comment: "Status shown before the first update check.")
		}

		nextCheckLabel.stringValue = ScanStatusFormatter.nextCheckText(lastCheck: lastCheck, interval: AutomationSettings.checkInterval, isChecking: isChecking)

		checkNowButton.isEnabled = !isChecking
		checkNowButton.title = isChecking
			? NSLocalizedString("CheckingNowAction", value: "Checking…", comment: "Button title while an update check is running.")
			: NSLocalizedString("CheckNowAction", value: "Check Now", comment: "Settings button that starts an update check immediately.")
	}

	/// Shows whether macOS will actually deliver update notifications.
	private func refreshNotificationAuthorizationStatus() {
		UNUserNotificationCenter.current().getNotificationSettings { settings in
			DispatchQueue.main.async {
				switch settings.authorizationStatus {
				case .authorized:
					self.notificationStatusLabel.stringValue = NSLocalizedString("NotificationsAllowedStatus", value: "System notifications are allowed", comment: "Notification permission status in settings.")
				case .denied:
					self.notificationStatusLabel.stringValue = NSLocalizedString("NotificationsDeniedStatus", value: "Notifications are blocked", comment: "Notification permission status in settings.")
				case .notDetermined:
					self.notificationStatusLabel.stringValue = NSLocalizedString("NotificationsNotDeterminedStatus", value: "Permission has not been requested", comment: "Notification permission status in settings.")
				case .provisional:
					self.notificationStatusLabel.stringValue = NSLocalizedString("NotificationsProvisionalStatus", value: "Notifications are delivered quietly", comment: "Notification permission status in settings.")
				case .ephemeral:
					self.notificationStatusLabel.stringValue = NSLocalizedString("NotificationsAllowedStatus", value: "System notifications are allowed", comment: "Notification permission status in settings.")
				@unknown default:
					self.notificationStatusLabel.stringValue = ""
				}
				self.notificationStatusLabel.textColor = settings.authorizationStatus == .denied ? .systemOrange : .secondaryLabelColor
				self.notificationSettingsButton.isHidden = settings.authorizationStatus != .denied
			}
		}
	}

	@objc private func openNotificationSettings() {
		guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
		NSWorkspace.shared.open(url)
	}


	// MARK: - Actions

	@objc private func toggleAutomaticChecks() {
		AutomationSettings.automaticallyChecksForUpdates = automaticCheckbox.state == .on
		intervalPopup.isEnabled = automaticCheckbox.state == .on
		notifyCheckbox.isEnabled = automaticCheckbox.state == .on

		if automaticCheckbox.state == .on {
			UpdateNotifier.shared.requestAuthorizationIfNeeded()
		}
	}

	@objc private func changeInterval() {
		AutomationSettings.checkIntervalHours = intervalPopup.selectedItem?.tag ?? 24
	}

	@objc private func toggleNotifications() {
		AutomationSettings.notifyAboutUpdates = notifyCheckbox.state == .on
		if notifyCheckbox.state == .on {
			UpdateNotifier.shared.requestAuthorizationIfNeeded()
		}
	}

	@objc private func toggleMenuBar() {
		AutomationSettings.showInMenuBar = menuBarCheckbox.state == .on
	}

	@objc private func checkNow() {
		guard !UpdateCheckCoordinator.shared.isChecking else { return }
		checkNowButton.isEnabled = false
		if !UpdateCheckCoordinator.shared.run() {
			checkNowButton.isEnabled = true
		}
		refreshScanStatus()
	}

	@objc private func toggleLoginItem() {
		let service = SMAppService.mainApp
		do {
			if loginCheckbox.state == .on {
				try service.register()
			} else {
				try service.unregister()
			}
		} catch {
			loginCheckbox.state = service.status == .enabled ? .on : .off
			presentLoginItemError(error)
			return
		}

		if service.status == .requiresApproval {
			presentApprovalNotice()
		}
	}


	// MARK: - Helpers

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

	private func notificationStatusRow() -> NSView {
		notificationStatusLabel.font = Theme.Font.caption()
		notificationStatusLabel.textColor = .secondaryLabelColor
		notificationSettingsButton.controlSize = .small
		notificationSettingsButton.isHidden = true

		let spacer = NSView()
		spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
		let row = NSStackView(views: [notificationStatusLabel, spacer, notificationSettingsButton])
		row.orientation = .horizontal
		row.alignment = .centerY
		row.spacing = 8
		row.translatesAutoresizingMaskIntoConstraints = false
		row.widthAnchor.constraint(equalToConstant: 400).isActive = true
		return row
	}

	private func intervalRow() -> NSView {
		let label = NSTextField(labelWithString: NSLocalizedString("CheckEvery", value: "Check every", comment: "Label before the automatic check interval popup."))
		let row = NSStackView(views: [label, intervalPopup])
		row.orientation = .horizontal
		row.alignment = .firstBaseline
		row.spacing = 8
		return row
	}

	private func sectionLabel(_ title: String) -> NSTextField {
		let label = NSTextField(labelWithString: title)
		label.font = Theme.Font.section()
		return label
	}

	private func noteLabel(_ text: String) -> NSTextField {
		let label = NSTextField(wrappingLabelWithString: text)
		label.font = Theme.Font.caption()
		label.textColor = .secondaryLabelColor
		label.preferredMaxLayoutWidth = 400
		return label
	}

	private func separator() -> NSBox {
		let box = NSBox()
		box.boxType = .separator
		box.translatesAutoresizingMaskIntoConstraints = false
		box.widthAnchor.constraint(equalToConstant: 400).isActive = true
		return box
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