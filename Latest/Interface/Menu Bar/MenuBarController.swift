//
//  MenuBarController.swift
//  Latest
//

import AppKit

/// Shows the number of available updates in the menu bar and provides quick actions.
final class MenuBarController: NSObject, NSMenuDelegate {

	private var mainWindowController: MainWindowController?
	private var statusItem: NSStatusItem?
	private let menu = NSMenu()
	private var updateCheckObserver: NSObjectProtocol?

	private lazy var headerItem = NSMenuItem(title: "Latest", action: nil, keyEquivalent: "")
	private lazy var lastCheckItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
	private lazy var nextCheckItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
	private lazy var updatesItem = NSMenuItem(title: NSLocalizedString("MenuBarUpdatesSection", value: "Available Updates", comment: "Menu bar section listing the available updates."), action: nil, keyEquivalent: "")
	private let updatesMenu = NSMenu()
	private lazy var openItem = NSMenuItem(title: NSLocalizedString("MenuBarOpenLatest", value: "Open Latest", comment: "Menu bar action that opens the main window."), action: #selector(openLatest), keyEquivalent: "o")
	private lazy var checkItem = NSMenuItem(title: NSLocalizedString("MenuBarCheckAction", value: "Check for Updates", comment: "Menu bar action to check for updates."), action: #selector(checkForUpdates), keyEquivalent: "r")
	private lazy var updateAllItem = NSMenuItem(title: NSLocalizedString("MenuBarUpdateAll", value: "Update All", comment: "Menu bar action to update all apps."), action: #selector(updateAll), keyEquivalent: "")
	private lazy var settingsItem = NSMenuItem(title: NSLocalizedString("MenuBarSettings", value: "Settings…", comment: "Menu bar action that opens settings."), action: #selector(openSettings), keyEquivalent: ",")
	private lazy var quitItem = NSMenuItem(title: NSLocalizedString("MenuBarQuit", value: "Quit Latest", comment: "Menu bar action that quits Latest."), action: #selector(quit), keyEquivalent: "q")

	init(mainWindowController: MainWindowController?) {
		self.mainWindowController = mainWindowController
		super.init()

		buildMenu()

		UpdateCheckCoordinator.shared.appProvider.addObserver(self) { [weak self] _ in
			DispatchQueue.main.async {
				self?.updateBadge()
			}
		}

		updateCheckObserver = NotificationCenter.default.addObserver(forName: .updateCheckDidFinish, object: nil, queue: .main) { [weak self] _ in
			self?.updateBadge()
		}
	}

	deinit {
		UpdateCheckCoordinator.shared.appProvider.removeObserver(self)
		if let updateCheckObserver {
			NotificationCenter.default.removeObserver(updateCheckObserver)
		}
	}


	// MARK: - Status Item

	/// Whether the menu bar item is currently shown.
	var isEnabled: Bool {
		get { statusItem != nil }
		set {
			if newValue {
				installStatusItem()
			} else {
				removeStatusItem()
			}
		}
	}

	private func installStatusItem() {
		guard statusItem == nil else { return }

		let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
		if let button = item.button {
			let image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Latest")
			image?.isTemplate = true
			button.image = image
			button.imagePosition = .imageLeading
			button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
		}
		item.menu = menu
		statusItem = item

		updateBadge()
	}

	private func removeStatusItem() {
		guard let statusItem else { return }
		NSStatusBar.system.removeStatusItem(statusItem)
		self.statusItem = nil
	}

	private func updateBadge() {
		guard let button = statusItem?.button else { return }

		let count = UpdateCheckCoordinator.shared.appProvider.visibleAppsWithUpdates.count
		let outcome = UpdateCheckCoordinator.shared.lastOutcome
		button.title = count > 0 ? " \(count)" : ""
		if outcome?.isFailed == true {
			button.toolTip = NSLocalizedString("ScanFailedStatus", value: "Update check failed", comment: "Menu bar tooltip when no app could be checked successfully.")
		} else if let outcome, outcome.isPartial {
			let format = NSLocalizedString("ScanPartialStatus", value: "%d apps could not be checked", comment: "Menu bar tooltip for a partial update check. The placeholder is the number of failed apps.")
			button.toolTip = String.localizedStringWithFormat(format, outcome.failedAppCount)
		} else {
			button.toolTip = count == 0
				? NSLocalizedString("MenuBarUpToDate", value: "Latest — Up to date", comment: "Menu bar tooltip when no updates are available.")
				: String(format: NSLocalizedString("MenuBarUpdatesAvailable", value: "Latest — %d updates available", comment: "Menu bar tooltip. The placeholder is the number of available updates."), count)
		}
		if let lastCheck = AutomationSettings.lastCheckDate, outcome?.isFailed != true {
			button.toolTip = (button.toolTip ?? "") + "\n" + ScanStatusFormatter.lastCheckedText(for: lastCheck)
		}
	}


	// MARK: - Menu

	private func buildMenu() {
		menu.autoenablesItems = false
		menu.delegate = self

		headerItem.isEnabled = false
		lastCheckItem.isEnabled = false
		nextCheckItem.isEnabled = false
		updatesItem.submenu = updatesMenu
		updatesItem.isHidden = true

		for item in [openItem, checkItem, updateAllItem, settingsItem, quitItem] {
			item.target = self
		}

		menu.addItem(headerItem)
		menu.addItem(lastCheckItem)
		menu.addItem(nextCheckItem)
		menu.addItem(updatesItem)
		menu.addItem(.separator())
		menu.addItem(openItem)
		menu.addItem(checkItem)
		menu.addItem(updateAllItem)
		menu.addItem(.separator())
		menu.addItem(settingsItem)
		menu.addItem(.separator())
		menu.addItem(quitItem)
	}

	func menuNeedsUpdate(_ menu: NSMenu) {
		let coordinator = UpdateCheckCoordinator.shared
		let count = coordinator.appProvider.visibleAppsWithUpdates.count
		let updatableCount = coordinator.appProvider.updatableApps.count
		let isChecking = coordinator.isChecking

		if isChecking {
			headerItem.title = NSLocalizedString("MenuBarChecking", value: "Latest — Checking…", comment: "Menu bar status while an update check is running.")
		} else if let outcome = coordinator.lastOutcome, outcome.isFailed {
			headerItem.title = NSLocalizedString("MenuBarScanFailed", value: "Latest — Update check failed", comment: "Menu bar status when no app could be checked successfully.")
		} else if let outcome = coordinator.lastOutcome, outcome.isPartial {
			let format = NSLocalizedString("MenuBarScanPartial", value: "Latest — %d apps could not be checked", comment: "Menu bar status for a partial update check. The placeholder is the number of failed apps.")
			headerItem.title = String.localizedStringWithFormat(format, outcome.failedAppCount)
		} else if count == 0 {
			headerItem.title = NSLocalizedString("MenuBarUpToDate", value: "Latest — Up to date", comment: "Menu bar status when no updates are available.")
		} else {
			headerItem.title = count == 1
				? NSLocalizedString("MenuBarOneUpdate", value: "Latest — 1 update available", comment: "Menu bar status when one update is available.")
				: String(format: NSLocalizedString("MenuBarUpdatesAvailable", value: "Latest — %d updates available", comment: "Menu bar status. The placeholder is the number of available updates."), count)
		}

		lastCheckItem.title = AutomationSettings.lastCheckDate.map { ScanStatusFormatter.lastCheckedText(for: $0) }
			?? NSLocalizedString("NoUpdateChecksYet", value: "No update checks yet", comment: "Menu bar status before the first update check.")
		nextCheckItem.title = ScanStatusFormatter.nextCheckText(lastCheck: AutomationSettings.lastCheckDate, interval: AutomationSettings.checkInterval, isChecking: isChecking)

		checkItem.title = isChecking
			? NSLocalizedString("MenuBarCheckingAction", value: "Checking…", comment: "Menu bar action while an update check is running.")
			: NSLocalizedString("MenuBarCheckAction", value: "Check for Updates", comment: "Menu bar action to check for updates.")
		checkItem.isEnabled = !isChecking

		updateAllItem.title = updateAllTitle(updatableCount: updatableCount, totalCount: count)
		updateAllItem.isEnabled = updatableCount > 0 && !isChecking

		rebuildUpdatesMenu()
	}

	/// Describes the update-all action without claiming it updates everything when only some apps
	/// can be updated inside Latest.
	private func updateAllTitle(updatableCount: Int, totalCount: Int) -> String {
		guard updatableCount > 0 else {
			return NSLocalizedString("MenuBarUpdateAll", value: "Update All", comment: "Menu bar action to update all apps.")
		}

		if updatableCount == totalCount {
			return String(format: NSLocalizedString("MenuBarUpdateAllCount", value: "Update All (%d)", comment: "Menu bar action to update all apps. The placeholder is the number of apps."), updatableCount)
		}

		return String(format: NSLocalizedString("UpdateSomeAppsCount", value: "Update %d Apps", comment: "Menu action that updates only the apps Latest can update itself. The placeholder is the number of apps."), updatableCount)
	}

	/// Lists the apps with available updates so they can be opened directly.
	private func rebuildUpdatesMenu() {
		updatesMenu.removeAllItems()

		let apps = UpdateCheckCoordinator.shared.appProvider.visibleAppsWithUpdates
		updatesItem.isHidden = apps.isEmpty

		for app in apps {
			let item = NSMenuItem(title: app.name, action: #selector(openUpdate(_:)), keyEquivalent: "")
			item.target = self
			item.representedObject = app.identifier
			updatesMenu.addItem(item)
		}
	}


	// MARK: - Actions

	@objc private func openLatest() {
		showMainWindow()
	}

	@objc private func checkForUpdates() {
		UpdateCheckCoordinator.shared.run()
	}

	@objc private func updateAll() {
		showMainWindow()
		resolvedMainWindowController?.updateAll(nil)
	}

	@objc private func openUpdate(_ sender: NSMenuItem) {
		guard let identifier = sender.representedObject as? App.Bundle.Identifier else { return }
		showMainWindow()
		resolvedMainWindowController?.showApp(with: identifier)
	}

	@objc private func openSettings() {
		SettingsWindowManager.shared.show()
	}

	@objc private func quit() {
		NSApp.terminate(nil)
	}


	// MARK: - Window Handling

	/// Brings the main window to the front, recreating the controller if needed.
	func showMainWindow() {
		NSApp.activate(ignoringOtherApps: true)

		if let controller = resolvedMainWindowController {
			controller.showWindow(nil)
			controller.window?.makeKeyAndOrderFront(nil)
			return
		}

		// The user closed the window and nothing retains its controller anymore.
		let storyboard = NSStoryboard(name: "Main", bundle: nil)
		guard let controller = storyboard.instantiateInitialController() as? MainWindowController else { return }
		mainWindowController = controller
		controller.showWindow(nil)
		controller.window?.makeKeyAndOrderFront(nil)
	}

	private var resolvedMainWindowController: MainWindowController? {
		if let mainWindowController {
			return mainWindowController
		}

		let controller = NSApp.windows
			.first(where: { $0.identifier?.rawValue == "MainWindow" })?
			.windowController as? MainWindowController
		mainWindowController = controller
		return controller
	}

}