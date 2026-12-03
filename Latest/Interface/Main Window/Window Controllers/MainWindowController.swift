//
//  MainWindowController.swift
//  Latest
//
//  Created by Max Langer on 27.02.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import Cocoa

/**
 This class controls the main window of the app. It includes the list of apps that have an update available as well as the release notes for the specific update.
 */
class MainWindowController: NSWindowController, NSMenuItemValidation, NSMenuDelegate, UpdateCheckProgressReporting {
    
	/// Encapsulates the main window items with their according tag identifiers
	private enum MainMenuItem: Int {
		case latest = 0, file, edit, view, window, help
	}
    
	/// The state of the app list shown in the sidebar.
	lazy var listModel = AppListModel(provider: UpdateCheckCoordinator.shared.appProvider)

    /// The detail view controller holding the release notes
    lazy var releaseNotesViewController : ReleaseNotesViewController = {
        guard let splitViewController = self.contentViewController as? NSSplitViewController,
            let secondItem = splitViewController.splitViewItems[1].viewController as? ReleaseNotesViewController else {
                return ReleaseNotesViewController()
        }
        
        return secondItem
    }()
    
    override func windowDidLoad() {
        super.windowDidLoad()

		self.window?.titlebarAppearsTransparent = true
		self.window?.titleVisibility = .visible
		self.window?.title = Bundle.main.localizedInfoDictionary?[kCFBundleNameKey as String] as! String
		self.window?.backgroundColor = Theme.Color.windowBackground
		self.window?.styleMask.insert(.fullSizeContentView)
		self.window?.toolbarStyle = .unified
		self.window?.autorecalculatesKeyViewLoop = true
		self.enforceMinimumWindowSize()

		// Set ourselves as the view menu delegate
		NSApplication.shared.mainMenu?.item(at: MainMenuItem.view.rawValue)?.submenu?.delegate = self

		UpdateCheckCoordinator.shared.progressDelegate = self
        self.window?.delegate = self

		self.listModel.onStatusChange = { [weak self] in self?.showScanStatus() }
		self.listModel.onSelectionChange = { [weak self] app in
			self?.releaseNotesViewController.display(releaseNotesFor: app)
		}

        if let splitViewController = self.contentViewController as? NSSplitViewController {
			splitViewController.splitView.autosaveName = "MainSplitView"

			let sidebarItem = splitViewController.splitViewItems[0]
			sidebarItem.canCollapse = false
			sidebarItem.minimumThickness = 320
			sidebarItem.maximumThickness = 420
			(sidebarItem.viewController as? SidebarViewController)?.show(self.listModel)

            let detailItem = splitViewController.splitViewItems[1]
            detailItem.collapseBehavior = .preferResizingSplitViewWithFixedSiblings
        }

		self.releaseNotesViewController.display(releaseNotesFor: nil)
		self.showScanStatus()
		self.listModel.checkForUpdates()
    }

	/// Shows the state of the update check in the title bar and on the Dock icon.
	private func showScanStatus() {
		self.window?.subtitle = self.listModel.statusText
		let count = UpdateCheckCoordinator.shared.appProvider.visibleUpdateCount
		NSApplication.shared.dockTile.badgeLabel = count == 0 ? nil : NumberFormatter().string(from: count as NSNumber)
	}

	/// Ensures the split layout has enough room for the sidebar and detail cards.
	private func enforceMinimumWindowSize() {
		guard let window = self.window else { return }

		let minimumSize = NSSize(width: 860, height: 560)
		window.minSize = minimumSize

		guard window.frame.width < minimumSize.width || window.frame.height < minimumSize.height else { return }

		var frame = window.frame
		frame.size.width = max(frame.width, minimumSize.width)
		frame.size.height = max(frame.height, minimumSize.height)
		window.setFrame(frame, display: true)
		window.center()
	}

    
    // MARK: - Action Methods
    
    /// Reloads the list / checks for updates
    @IBAction func reload(_ sender: Any?) {
		self.listModel.checkForUpdates()
    }

    /// Performs all available built-in updates.
    @IBAction func updateAll(_ sender: Any?) {
		self.listModel.updateAll()
    }

	@IBAction func performFindPanelAction(_ sender: Any?) {
		self.listModel.searchFocusRequest += 1
	}

	// MARK: Selected App

	@IBAction func updateApp(_ sender: Any?) {
		guard let app = self.listModel.selectedApp else { return }
		self.listModel.update(app)
	}

	@IBAction func openApp(_ sender: Any?) {
		guard let app = self.listModel.selectedApp else { return }
		self.listModel.open(app)
	}

	@IBAction func showAppInFinder(_ sender: Any?) {
		guard let app = self.listModel.selectedApp else { return }
		self.listModel.reveal(app)
	}

	@IBAction func visitWebsite(_ sender: NSMenuItem?) {
		NSWorkspace.shared.open(URL(string: "https://github.com/tnalbant/tidemark")!)
    }
	
    
	fileprivate func validate(_ selector: Selector) -> Bool {
		switch selector {
		case #selector(updateAll(_:)):
			!UpdateCheckCoordinator.shared.appProvider.updatableApps.isEmpty
		case #selector(reload(_:)):
			!self.listModel.isChecking
		case #selector(openApp(_:)), #selector(showAppInFinder(_:)):
			self.listModel.selectedApp != nil
		case #selector(updateApp(_:)):
			self.listModel.selectedApp.map { $0.updateAvailable && !$0.isUpdating } ?? false
		default:
			true
		}
	}


    // MARK: Menu Item

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else {
            return true
        }

        switch action {
		// Only allow the find item
		case #selector(performFindPanelAction(_:)):
			return menuItem.tag == 1
		case #selector(updateApp(_:)):
			if let app = self.listModel.selectedApp {
				menuItem.title = app.updateTitle
			}
			return validate(action)
        default:
            return validate(action)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items.forEach { (menuItem) in
			// Sort By menu constructed dynamically
			if menuItem.identifier == NSUserInterfaceItemIdentifier(rawValue: "sortByMenu") {
				menuItem.submenu?.items = sortByMenuItems
			}

            guard let action = menuItem.action else { return }
            
            switch action {
			case #selector(toggleShowInstalledUpdates(_:)):
                menuItem.state = AppListSettings.shared.showInstalledUpdates ? .on : .off
			case #selector(toggleShowIgnoredUpdates(_:)):
                menuItem.state = AppListSettings.shared.showIgnoredUpdates ? .on : .off
            default:
                ()
            }
		}
    }
	
	private var sortByMenuItems: [NSMenuItem] {
		AppListSettings.SortOptions.allCases.map { order in
			let item = NSMenuItem(title: order.displayName, action: #selector(changeSortOrder), keyEquivalent: "")
			item.representedObject = order
			item.state = AppListSettings.shared.sortOrder == order ? .on : .off
			
			return item
		}
	}
    
    
    // MARK: - Update Checker Progress Delegate
	
	func updateCheckerDidStartScanningForApps(_ updateChecker: UpdateCheckCoordinator) {
		self.listModel.scanStarted()
	}

	func updateChecker(_ updateChecker: UpdateCheckCoordinator, didStartCheckingApps numberOfApps: Int) {
		self.listModel.scanCounting(numberOfApps)
	}

	func updateChecker(_ updateChecker: UpdateCheckCoordinator, didCheckApp: App) {
		self.listModel.scanAdvanced()
    }

	func updateCheckerDidFinishCheckingForUpdates(_ updateChecker: UpdateCheckCoordinator) {
		self.listModel.scanFinished()
	}

	@IBAction func changeSortOrder(_ sender: NSMenuItem?) {
		AppListSettings.shared.sortOrder = sender?.representedObject as! AppListSettings.SortOptions
	}

	@IBAction func toggleShowInstalledUpdates(_ sender: NSMenuItem?) {
		AppListSettings.shared.showInstalledUpdates.toggle()
	}
	
	@IBAction func toggleShowIgnoredUpdates(_ sender: NSMenuItem?) {
		AppListSettings.shared.showIgnoredUpdates.toggle()
	}

	func showApp(with identifier: App.Bundle.Identifier) {
		self.showWindow(nil)
		self.window?.makeKeyAndOrderFront(nil)
		self.listModel.select(identifier)
	}
    
    // MARK: - Private Methods
    	
    private func showReleaseNotes(_ show: Bool, animated: Bool) {
        guard let splitViewController = self.contentViewController as? NSSplitViewController else {
            return
        }
        
        let detailItem = splitViewController.splitViewItems[1]
        
        if animated {
            detailItem.animator().isCollapsed = !show
        } else {
            detailItem.isCollapsed = !show
        }
        
        if !show {
            // Deselect current app
            self.listModel.selection = nil
        }
    }
	
}

extension MainWindowController: NSWindowDelegate {
	
	@available(macOS, deprecated: 11.0)
	func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
		// Always position sheets at the top of the window, ignoring toolbar insets
		return NSRect(x: rect.minX, y: window.frame.height, width: rect.width, height: rect.height)
	}
    
}
