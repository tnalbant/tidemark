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

	private lazy var headerItem = NSMenuItem(title: "Tidemark", action: nil, keyEquivalent: "")
	private lazy var lastCheckItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
	private lazy var nextCheckItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
	private lazy var updatesItem = NSMenuItem(title: NSLocalizedString("MenuBarUpdatesSection", value: "Available Updates", comment: "Menu bar section listing the available updates."), action: nil, keyEquivalent: "")
	private let updatesMenu = NSMenu()
	private lazy var openItem = NSMenuItem(title: NSLocalizedString("MenuBarOpenLatest", value: "Open Tidemark", comment: "Menu bar action that opens the main window."), action: #selector(openLatest), keyEquivalent: "o")
	private lazy var checkItem = NSMenuItem(title: NSLocalizedString("MenuBarCheckAction", value: "Check for Updates", comment: "Menu bar action to check for updates."), action: #selector(checkForUpdates), keyEquivalent: "r")
	private lazy var updateAllItem = NSMenuItem(title: NSLocalizedString("MenuBarUpdateAll", value: "Update All", comment: "Menu bar action to update all apps."), action: #selector(updateAll), keyEquivalent: "")
	private lazy var settingsItem = NSMenuItem(title: NSLocalizedString("MenuBarSettings", value: "Settings…", comment: "Menu bar action that opens settings."), action: #selector(openSettings), keyEquivalent: ",")
	private lazy var quitItem = NSMenuItem(title: NSLocalizedString("MenuBarQuit", value: "Quit Tidemark", comment: "Menu bar action that quits Latest."), action: #selector(quit), keyEquivalent: "q")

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
			button.image = Self.statusImage(warning: false)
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

		let coordinator = UpdateCheckCoordinator.shared
		let state = coordinator.summaryState
		let outcome = coordinator.lastOutcome
		if case .updatesAvailable(let count) = state {
			button.title = " \(count)"
			button.toolTip = String(format: NSLocalizedString("MenuBarUpdatesAvailable", value: "Tidemark — %d updates available", comment: "Menu bar tooltip. The placeholder is the number of available updates."), count)
		} else {
			button.title = ""
			button.toolTip = state.isUpToDate
				? NSLocalizedString("MenuBarUpToDate", value: "Tidemark — Up to date", comment: "Menu bar tooltip when no updates are available.")
				: state.text
		}
		if let lastCheck = AutomationSettings.lastCheckDate, outcome?.isFailed != true {
			button.toolTip = (button.toolTip ?? "") + "\n" + ScanStatusFormatter.lastCheckedText(for: lastCheck)
		}

		// A failed or partial scan must be visible without hovering: swap in a warning glyph (a
		// different shape, so it does not rely on color in a template image) and say so to VoiceOver.
		var accessibilityText = button.toolTip?.components(separatedBy: "\n").first ?? "Tidemark"
		if !accessibilityText.hasPrefix("Tidemark") {
			accessibilityText = "Tidemark — " + accessibilityText
		}
		var hasScanProblem = false
		if !coordinator.isChecking, let outcome, outcome.isFailed || outcome.isPartial {
			hasScanProblem = true
			// When the summary already is the problem, the tooltip says it; otherwise append it.
			let problemState: UpdateSummaryState = outcome.isFailed ? .failed(failedApps: outcome.failedAppCount) : .partial(failedApps: outcome.failedAppCount)
			if state != problemState {
				accessibilityText += ", " + problemState.text
				button.toolTip = (button.toolTip ?? "") + "\n" + problemState.text
			}
		}
		button.image = Self.statusImage(warning: hasScanProblem)
		button.setAccessibilityLabel(accessibilityText)
	}

	/// The glyph of the status item, with a distinct warning variant.
	private static func statusImage(warning: Bool) -> NSImage? {
		let image: NSImage?
		if warning {
			image = NSImage(systemSymbolName: "exclamationmark.arrow.triangle.2.circlepath", accessibilityDescription: nil)
				?? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
		} else {
			// The app's own mark: the letter T inside two circling arrows.
			image = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
			image?.size = NSSize(width: 18, height: 18)
		}
		image?.isTemplate = true
		return image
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
		let count = coordinator.appProvider.visibleUpdateCount
		let updatableCount = coordinator.appProvider.updatableApps.count
		let isChecking = coordinator.isChecking

		switch coordinator.summaryState {
		case .checking:
			headerItem.title = NSLocalizedString("MenuBarChecking", value: "Tidemark — Checking…", comment: "Menu bar status while an update check is running.")
		case .failed:
			headerItem.title = NSLocalizedString("MenuBarScanFailed", value: "Tidemark — Update check failed", comment: "Menu bar status when no app could be checked successfully.")
		case .partial(let failedApps):
			let format = NSLocalizedString("MenuBarScanPartial", value: "Tidemark — %d apps could not be checked", comment: "Menu bar status for a partial update check. The placeholder is the number of failed apps.")
			headerItem.title = String.localizedStringWithFormat(format, failedApps)
		case .upToDate:
			headerItem.title = NSLocalizedString("MenuBarUpToDate", value: "Tidemark — Up to date", comment: "Menu bar status when no updates are available.")
		case .updatesAvailable:
			headerItem.title = count == 1
				? NSLocalizedString("MenuBarOneUpdate", value: "Tidemark — 1 update available", comment: "Menu bar status when one update is available.")
				: String(format: NSLocalizedString("MenuBarUpdatesAvailable", value: "Tidemark — %d updates available", comment: "Menu bar status. The placeholder is the number of available updates."), count)
		case .neverChecked, .hiddenUpdates, .noUpdates, .nothingToCheck:
			headerItem.title = "Tidemark — " + coordinator.summaryState.text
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