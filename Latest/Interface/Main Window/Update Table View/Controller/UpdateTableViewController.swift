//
//  ViewController.swift
//  Latest
//
//  Created by Max Langer on 15.02.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import Cocoa
import os

/**
 This is the class handling the update process and displaying its results
 */
class UpdateTableViewController: NSViewController, NSMenuItemValidation, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, Observer {
	
	var id = UUID()
	
    /// The array holding the apps that have an update available.
	var snapshot: AppListSnapshot = AppListSnapshot(withApps: [], filterQuery: nil) {
		didSet {
			self.updatePlaceholderVisibility()
		}
	}
	
	/// Convenience for accessing apps that should be displayed in the table.
	var apps: [AppListSnapshot.Entry] {
		return self.snapshot.entries
	}
	        
    /// The detail view controller that shows the release notes
    weak var releaseNotesViewController : ReleaseNotesViewController?
    
    /// The empty state label centered in the list view indicating that no updates are available
    @IBOutlet weak var placeholderLabel: NSTextField!
	
	/// The label indicating how many updates are available
    @IBOutlet weak var updatesLabel: NSTextField!
        
	private var emptyStateView: EmptyStateView?

    /// The menu displayed on secondary clicks on cells in the list
    @IBOutlet weak var tableViewMenu: NSMenu!
    
	/// The constraint controlling the top constraint of the table view.
	@IBOutlet weak var topTableConstraint: NSLayoutConstraint!

	/// The Quiet Pro header shown above the search field and filters.
	private let sidebarHeaderView = NSStackView()
	private let eyebrowLabel = NSTextField(labelWithString: "")
	private let headlineLabel = NSTextField(wrappingLabelWithString: "")
	private let listFilterControl = ListFilterControl()
	private weak var sidebarHeaderTopConstraint: NSLayoutConstraint?
	private weak var sidebarTableTopConstraint: NSLayoutConstraint?
	private var sidebarAppearanceObservation: NSKeyValueObservation?

	/// The currently selected app within the UI.
	///
	/// Selection only happens through `selectApp(at:)`, which takes the app from the snapshot. If an app that is not
	/// part of the snapshot is ever assigned, that is logged instead of crashing the app.
	var selectedApp: App? {
		didSet {
			if let app = self.selectedApp, !self.snapshot.contains(app) {
				Logger.update.error("Selected an app that is not part of the list: \(app.bundleIdentifier, privacy: .public)")
			}
		}
	}

	/// The index of the currently selected app within the UI.
	var selectedAppIndex: Int? {
		if let app = self.selectedApp {
			return self.snapshot.index(of: app)
		}
		
		return nil
	}
	
    
    // MARK: - View Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        if let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "MLMUpdateCellIdentifier"), owner: self) {
            self.tableView.rowHeight = cell.frame.height
        }
                        
        self.tableViewMenu.delegate = self
        self.tableView.menu = self.tableViewMenu
		
		AppListSettings.shared.add(self, handler: self.updateSnapshot)
        
		UpdateCheckCoordinator.shared.appProvider.addObserver(self) { newValue in
			self.scheduleTableViewUpdate(with: AppListSnapshot(withApps: newValue, filterQuery: self.snapshot.filterQuery, filter: self.snapshot.filter), animated: true)
			self.updateTitleAndBatch()
		}
		
		self.updatesLabel.isHidden = true
		self.tableView.style = .sourceList
		self.tableView.target = self
		self.tableView.doubleAction = #selector(performPrimaryAction(_:))
		self.tableView.backgroundColor = Theme.Color.sidebar
		self.tableView.enclosingScrollView?.drawsBackground = false

		self.setupSidebarHeader()
		self.setupEmptyState()
		self.restoreListFilter()
		self.view.wantsLayer = true
		self.sidebarAppearanceObservation = self.view.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
			self?.view.effectiveAppearance.performAsCurrentDrawingAppearance {
				self?.view.layer?.backgroundColor = Theme.Color.sidebar.cgColor
			}
		}
		self.view.effectiveAppearance.performAsCurrentDrawingAppearance {
			self.view.layer?.backgroundColor = Theme.Color.sidebar.cgColor
		}
    }
    
    override func viewWillAppear() {
        super.viewWillAppear()
		
		// Setup title
		self.refreshScanStatus()
		
		// Pin the Quiet Pro header below the window toolbar and the list below the header.
		if let contentLayoutGuide = self.view.window?.contentLayoutGuide {
			self.sidebarHeaderTopConstraint?.isActive = false
			let headerTop = NSLayoutConstraint(item: self.sidebarHeaderView, attribute: .top, relatedBy: .equal, toItem: contentLayoutGuide, attribute: .top, multiplier: 1.0, constant: 12)
			headerTop.isActive = true
			self.sidebarHeaderTopConstraint = headerTop
		}

		if self.sidebarTableTopConstraint == nil, let scrollView = self.tableView.enclosingScrollView {
			self.topTableConstraint.isActive = false
			let tableTop = scrollView.topAnchor.constraint(equalTo: self.sidebarHeaderView.bottomAnchor)
			tableTop.isActive = true
			self.sidebarTableTopConstraint = tableTop
			scrollView.contentInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
			scrollView.scrollerInsets = .init(top: 0, left: 0, bottom: 10, right: 0)
		}
		self.updateSidebarHeadline()
		self.view.window?.makeFirstResponder(nil)

		// The header was added above the table, which would make VoiceOver read the list before the
		// search field and filters. List it first so the reading order matches the visual and Tab order.
		self.view.setAccessibilityChildren([self.sidebarHeaderView] + self.view.subviews.filter { $0 !== self.sidebarHeaderView })
	}
	
	deinit {
		AppListSettings.shared.remove(self)
	}
    
    
    // MARK: - TableView Stuff
    
    /// The table view displaying the list
    @IBOutlet weak var tableView: NSTableView!
    
	func updateSnapshot() {
		self.scheduleTableViewUpdate(with: self.snapshot.updated(), animated: true)
		self.updateTitleAndBatch()
	}
	
	
    // MARK: Table View Delegate
	
	private func contentCell(for app: App) -> NSView? {
        guard let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "MLMUpdateCellIdentifier"), owner: self) as? UpdateCell else {
            return nil
        }
		
		// Only update image if needed, as this might result in flicker
		let needsIcon = cell.app != app
		cell.app = app

		if needsIcon {
			IconCache.shared.icon(for: app) { [weak cell] (image) in
				// The icon can arrive after the cell was reused for another app.
				guard let cell, cell.app?.identifier == app.identifier else { return }
				cell.imageView?.image = image
			}
		}
		cell.filterQuery = self.snapshot.filterQuery

        return cell
	}
	
	private func headerCell(of section: AppListSnapshot.Section) -> NSView? {
		let view = self.tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: "MLMUpdateCellSectionIdentifier"), owner: self) as? UpdateGroupCellView
		
		view?.section = section
		
		return view
	}
    
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
		// Ensure the index is valid
		guard row >= 0 && row < self.apps.count else { return nil }
		
		switch self.apps[row] {
		case .app(let app):
			return self.contentCell(for: app)
		case .section(let section):
			return self.headerCell(of: section)
		}
    }
    
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
		// Ensure the index is valid
		guard row >= 0 && row < self.apps.count else { return nil }
		
		if self.snapshot.isSectionHeader(at: row) {
			guard let view = tableView.rowView(atRow: row, makeIfNecessary: false) else {
				return UpdateGroupRowView()
			}
			
			return view
		}

		return tableView.rowView(atRow: row, makeIfNecessary: false) as? UpdateRowView ?? UpdateRowView()
    }
    
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
		// Ensure the index is valid
		guard row >= 0 && row < self.apps.count else { return -1 }
		return self.snapshot.isSectionHeader(at: row) ? 27 : 65
    }
    
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
		// Ensure the index is valid
		guard row >= 0 && row < self.apps.count else { return false }
        return self.snapshot.isSectionHeader(at: row)
    }
    
    func tableView(_ tableView: NSTableView, rowActionsForRow row: Int, edge: NSTableView.RowActionEdge) -> [NSTableViewRowAction] {
		// Ensure the index is valid
		guard row >= 0 && row < self.apps.count else { return [] }

		// Prevent section headers from displaying row actions
		if self.snapshot.isSectionHeader(at: row) { return [] }
		
        if edge == .trailing {
			guard let app = self.snapshot.app(at: row) else { return [] }
			
			// Don't provide an update action if the app has no update available
			if !app.updateAvailable || app.isUpdating {
				return []
			}
			
            let action = NSTableViewRowAction(style: .regular, title: updateTitle(for: app), handler: { (action, row) in
                self.updateApp(atIndex: row)
				tableView.rowActionsVisible = false
            })
			
			action.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
			action.backgroundColor = .systemCyan
			
            return [action]
        } else if edge == .leading {
			let open = NSTableViewRowAction(style: .regular, title: NSLocalizedString("OpenAction", comment: "Action to open a given app.")) { action, row in
				self.openApp(at: row)
				tableView.rowActionsVisible = false
			}
			open.image = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: nil)
			
            let reveal = NSTableViewRowAction(style: .regular, title: NSLocalizedString("RevealAction", comment: "Revea in Finder Row action"), handler: { (action, row) in
                self.showAppInFinder(at: row)
				tableView.rowActionsVisible = false
            })
			reveal.backgroundColor = .systemGray
			reveal.image = NSImage(systemSymbolName: "finder", accessibilityDescription: nil)
			
            return [open, reveal]
        }
        
        return []
    }
    
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
		// Ensure the index is valid
		guard row >= 0 && row < self.apps.count else { return false }

        return !self.snapshot.isSectionHeader(at: row)
    }
    
    func tableViewSelectionDidChange(_ notification: Notification) {
        self.selectApp(at: self.tableView.selectedRow)
    }
    
    // MARK: Table View Data Source
    
    func numberOfRows(in tableView: NSTableView) -> Int {
		return self.apps.count
    }
	
	
	// MARK: Update Scheduling
	
	/// The next snapshot to be applied to the table view.
	private var newSnapshot: AppListSnapshot?
	
	/// Whether an table view update is already scheduled.
	private var tableViewUpdateScheduled = false
	
	/// Whether a table view update is currently ongoing.
	private var tableViewUpdateInProgress = false
	
	/// Schedules a table view update with the given snapshot.
	func scheduleTableViewUpdate(with snapshot: AppListSnapshot, animated: Bool) {
		self.newSnapshot = snapshot

		if self.tableViewUpdateInProgress {
			self.tableViewUpdateScheduled = true
			return
		}
				
		if animated {
			if self.tableViewUpdateScheduled {
				return
			}

			self.tableViewUpdateScheduled = true
			self.perform(#selector(updateTableViewAnimated), with: nil, afterDelay: 0.1)
			return
		}
		
		self.tableViewUpdateScheduled = false
		self.newSnapshot = nil
		self.snapshot = snapshot
		self.tableView.reloadData()
		
		// Update selected app
		self.ensureSelection()
	}
	
	@objc func updateTableViewAnimated() {
		guard self.tableViewUpdateScheduled, let snapshot = newSnapshot else {
			return
		}
		self.tableViewUpdateScheduled = false
		self.tableViewUpdateInProgress = true
		
		let oldSnapshot = self.snapshot
		self.snapshot = snapshot
		self.newSnapshot = nil
		self.updateTableView(with: oldSnapshot, with: self.snapshot)
		
		// Update selected app
		self.ensureSelection()
		
		self.tableViewUpdateInProgress = false
		self.updateTableViewAnimated()
	}
    
    
    // MARK: - Public Methods
    
    /// Triggers the update checking mechanism
    func checkForUpdates() {
		UpdateCheckCoordinator.shared.run()
		self.view.window?.makeFirstResponder(self)
    }

	/// Performs the primary action for a double-clicked row.
	///
	/// Updates apps with an available update and opens apps that are already up to date.
	@objc private func performPrimaryAction(_ sender: NSTableView) {
		let row = sender.clickedRow
		guard row >= 0, let app = self.app(at: row) else { return }

		if app.updateAvailable && !app.isUpdating {
			self.updateApp(atIndex: row)
		} else {
			app.open()
		}
	}

	/// Selects the app with the given identifier, if it is part of the list.
	func selectApp(with identifier: App.Bundle.Identifier) {
		guard let index = self.snapshot.entries.firstIndex(where: { entry in
			guard case .app(let app) = entry else { return false }
			return app.identifier == identifier
		}) else { return }

		self.selectApp(at: index)
	}

    /**
    Selects the app at the given index.
     - parameter index: The index of the given app. If nil, the currently selected app is deselected.
     */
    func selectApp(at index: Int?) {
        guard let index = index, index >= 0, let app = self.snapshot.app(at: index) else {
			self.selectedApp = nil
            self.tableView.deselectAll(nil)
			self.scrubber?.animator().selectedIndex = -1
			
			// Clear release notes
			if let detailViewController = self.releaseNotesViewController {
				detailViewController.display(releaseNotesFor: nil)
			}
            
            return
        }
        
		// The app object is replaced when it changes (e.g. after an update), so only skip if nothing relevant changed.
		if index == self.tableView.selectedRow && !App.needsDetailRefresh(from: self.selectedApp, to: app) {
			return
		}
		
		self.scrubber?.animator().scrollItem(at: index, to: .center)
		self.scrubber?.animator().selectedIndex = index
        
        self.tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        self.tableView.scrollRowToVisible(index)
			
		self.selectedApp = app
		self.releaseNotesViewController?.display(releaseNotesFor: app)
    }
    
    
    // MARK: - Menu Item Stuff
	
	private func rowIndex(forMenuItem menuItem: NSMenuItem?) -> Int {
		guard let app = menuItem?.representedObject as? App, let index = self.snapshot.index(of: app) else { return self.tableView.selectedRow }
		return index
	}
    
    /// Open a single app
    @IBAction func updateApp(_ sender: NSMenuItem?) {
		self.updateApp(atIndex: self.rowIndex(forMenuItem: sender))
    }
	
	@IBAction func ignoreApp(_ sender: NSMenuItem?) {
		self.setIgnored(true, forAppAt: self.rowIndex(forMenuItem: sender))
	}
	
	@IBAction func unignoreApp(_ sender: NSMenuItem?) {
		self.setIgnored(false, forAppAt: self.rowIndex(forMenuItem: sender))
	}
	
	/// Skips the currently available version of the selected app.
	@IBAction func skipVersion(_ sender: NSMenuItem?) {
		guard let app = self.app(at: self.rowIndex(forMenuItem: sender)) else { return }
		
		SkippedVersions.skip(app.remoteVersion, for: app.bundleIdentifier)
		self.updateSnapshot()
	}
	
	/// Opens the selected app
	@IBAction func openApp(_ sender: NSMenuItem?) {
		self.openApp(at: self.rowIndex(forMenuItem: sender))
	}
    
    /// Show the bundle of an app in Finder
    @IBAction func showAppInFinder(_ sender: NSMenuItem?) {
        self.showAppInFinder(at: self.rowIndex(forMenuItem: sender))
    }
    
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else {
            return true
        }
        
		let index = self.rowIndex(forMenuItem: menuItem)
		guard index >= 0, let app = self.snapshot.app(at: index) else {
			return false
		}
		
		switch action {
		case #selector(updateApp(_:)):
			menuItem.title = updateTitle(for: app)
			return app.updateAvailable && !app.isUpdating
		case #selector(openApp(_:)), #selector(showAppInFinder(_:)):
            return true
		case #selector(ignoreApp(_:)):
			menuItem.isHidden = app.isIgnored
			return true
		case #selector(unignoreApp(_:)):
			menuItem.isHidden = !app.isIgnored
			return true
		case #selector(skipVersion(_:)):
			menuItem.isHidden = !app.updateAvailable
			return app.updateAvailable
        default:
            ()
        }
		
		return false
    }
    
    // MARK: Delegate
    
    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = self.tableView.clickedRow
        let app = row >= 0 && !self.snapshot.isSectionHeader(at: row) ? self.snapshot.app(at: row) : nil
		menu.items.forEach { $0.representedObject = app }
    }
    
	
	// MARK: - Search
	
	/// The search field used for filtering apps
	@IBOutlet weak var searchField: NSSearchField!
	
	
	// MARK: - Actions
	
    /// Updates the app at the given index.
    private func updateApp(atIndex index: Int) {
		guard let app = self.app(at: index) else { return }
		
		// Delay update to improve animations
        DispatchQueue.main.async {
			app.performUpdate()
        }
    }
	
	/// Sets the ignored state for the app at the given index
	private func setIgnored(_ ignored: Bool, forAppAt index: Int) {
		guard let app = self.app(at: index) else { return }
		UpdateCheckCoordinator.shared.appProvider.setIgnoredState(ignored, for: app)
	}
    
	/// Opens the app at a given index.
	private func openApp(at index: Int) {
		self.app(at: index)?.open()
	}
	
    /// Reveals the app at a given index in Finder
    private func showAppInFinder(at index: Int) {
		self.app(at: index)?.showInFinder()
    }
	
	/// Returns the app at the given index, if available.
	private func app(at index: Int) -> App? {
		guard index >= 0 && index < self.apps.count else {
			return nil
		}

		return self.snapshot.app(at: index)
	}
	
	
	// MARK: - Interface Updating
    
    /// Updates the UI depending on available updates (show empty states or update list)
    private func updatePlaceholderVisibility() {
		let showPlaceholder = self.apps.isEmpty
		let isChecking = UpdateCheckCoordinator.shared.isChecking
		
		self.tableView.isHidden = showPlaceholder
		self.placeholderLabel.isHidden = true
		self.emptyStateView?.isHidden = !showPlaceholder
		guard showPlaceholder else { return }

		// Which updates the list settings hide, and why. Computed from the snapshot's own apps so the
		// reason always matches the list the user is looking at.
		let settings = AppListSettings.shared
		let hiddenApps = self.snapshot.apps.filter { $0.updateAvailable && !$0.isIgnored && !$0.isVersionSkipped && !$0.isVisible(with: settings) }
		var hiddenUpdates: (count: Int, reason: HiddenUpdatesReason)?
		if !hiddenApps.isEmpty {
			hiddenUpdates = (hiddenApps.count, HiddenUpdatesReason(
				limitedSupport: hiddenApps.contains { !settings.includeAppsWithLimitedSupport && $0.source.supportState == .limited },
				unsupported: hiddenApps.contains { !settings.includeUnsupportedApps && !$0.supported }
			))
		}

		// Only worth asking when the selected filter is not the full list.
		let hasAppsInOtherFilters = self.snapshot.filter != .all && !AppListSnapshot(withApps: self.snapshot.apps, filterQuery: nil, filter: .all).entries.isEmpty

		let state = EmptyState.resolve(
			query: self.snapshot.filterQuery,
			filter: self.snapshot.filter,
			hasAppsInOtherFilters: hasAppsInOtherFilters,
			isChecking: isChecking,
			hiddenUpdates: hiddenUpdates,
			lastOutcome: UpdateCheckCoordinator.shared.lastOutcome,
			lastCheck: AutomationSettings.lastCheckDate
		)
		self.emptyStateView?.configure(with: state)

		// The action has to fix the reason that is actually shown.
		switch state {
		case .noSearchResults:
			self.emptyStateView?.onAction = { [weak self] in self?.clearSearch() }
		case .emptyFilter:
			self.emptyStateView?.onAction = { [weak self] in self?.listFilterControl.selectedFilter = .all }
		case .hiddenUpdates(_, let reason):
			self.emptyStateView?.onAction = {
				if reason.limitedSupport {
					AppListSettings.shared.includeAppsWithLimitedSupport = true
				}
				if reason.unsupported {
					AppListSettings.shared.includeUnsupportedApps = true
				}
			}
		default:
			self.emptyStateView?.onAction = { [weak self] in self?.checkForUpdates() }
		}
    }

	/// Empties the search field and shows the unfiltered list again.
	private func clearSearch() {
		self.searchField.stringValue = ""
		self.searchFieldTextDidChange(self.searchField)
	}
    
	/// Builds the Quiet Pro sidebar header and moves the storyboard search field into it.
	private func setupSidebarHeader() {
		guard let searchField = self.searchField else { return }

		for constraint in self.view.constraints where constraint.firstItem === searchField || constraint.secondItem === searchField {
			constraint.isActive = false
		}
		searchField.removeFromSuperview()

		let eyebrow = NSLocalizedString("AppUpdatesEyebrow", value: "APP UPDATES", comment: "Small uppercase label above the update headline.")
		self.eyebrowLabel.attributedStringValue = NSAttributedString(string: eyebrow, attributes: [
			.font: Theme.Font.eyebrow(),
			.foregroundColor: NSColor.tertiaryLabelColor,
			.kern: 0.8
		])
		self.eyebrowLabel.maximumNumberOfLines = 1

		self.headlineLabel.font = Theme.Font.headline()
		self.headlineLabel.textColor = .labelColor
		self.headlineLabel.maximumNumberOfLines = 2
		self.headlineLabel.lineBreakMode = .byWordWrapping
		self.headlineLabel.preferredMaxLayoutWidth = 280
		self.headlineLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

		searchField.font = .systemFont(ofSize: 13)
		searchField.setAccessibilityLabel(NSLocalizedString("SearchFieldAccessibilityLabel", value: "Search apps", comment: "Accessibility label of the search field above the app list."))
		searchField.setAccessibilityHelp(NSLocalizedString("SearchFieldAccessibilityHelp", value: "Type an app name to filter the list.", comment: "Accessibility help of the search field above the app list."))
		searchField.toolTip = searchField.accessibilityHelp()
		searchField.setContentHuggingPriority(.required, for: .vertical)
		let searchHeight = searchField.heightAnchor.constraint(equalToConstant: 38)
		searchHeight.priority = .required
		searchHeight.isActive = true

		self.sidebarHeaderView.orientation = .vertical
		self.sidebarHeaderView.alignment = .leading
		self.sidebarHeaderView.spacing = 0
		self.sidebarHeaderView.detachesHiddenViews = false
		self.sidebarHeaderView.edgeInsets = NSEdgeInsets(top: 22, left: 20, bottom: 14, right: 20)
		self.sidebarHeaderView.translatesAutoresizingMaskIntoConstraints = false
		self.sidebarHeaderView.addArrangedSubview(self.eyebrowLabel)
		self.sidebarHeaderView.addArrangedSubview(self.headlineLabel)
		self.sidebarHeaderView.addArrangedSubview(searchField)
		self.sidebarHeaderView.addArrangedSubview(self.listFilterControl)
		let searchWidth = searchField.widthAnchor.constraint(equalTo: self.sidebarHeaderView.widthAnchor, constant: -40)
		searchWidth.isActive = true
		self.sidebarHeaderView.setCustomSpacing(4, after: self.eyebrowLabel)
		self.sidebarHeaderView.setCustomSpacing(16, after: self.headlineLabel)
		self.sidebarHeaderView.setCustomSpacing(12, after: searchField)

		self.listFilterControl.onSelection = { [weak self] filter in
			self?.applyListFilter(filter)
		}

		self.updatesLabel.superview?.isHidden = true
		self.view.addSubview(self.sidebarHeaderView, positioned: .above, relativeTo: self.tableView.enclosingScrollView)
		let initialHeaderTop = self.sidebarHeaderView.topAnchor.constraint(equalTo: self.view.topAnchor, constant: 12)
		NSLayoutConstraint.activate([
			self.sidebarHeaderView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
			self.sidebarHeaderView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
			initialHeaderTop
		])
		self.sidebarHeaderTopConstraint = initialHeaderTop
		self.updateSidebarHeadline()
	}

	/// Updates the large headline in the sidebar.
	private func updateSidebarHeadline() {
		let state = UpdateCheckCoordinator.shared.summaryState
		let headline: String
		var highlightedCount: Int?
		if case .updatesAvailable(let count) = state {
			let format = NSLocalizedString("AppsWaitingHeadline", value: "%d apps waiting for you", comment: "Large sidebar headline. The placeholder is the number of apps with updates.")
			headline = String.localizedStringWithFormat(format, count)
			highlightedCount = count
		} else {
			headline = state.text
		}

		let attributed = NSMutableAttributedString(string: headline)
		attributed.addAttribute(.font, value: Theme.Font.headline(), range: NSRange(location: 0, length: attributed.length))
		attributed.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: attributed.length))
		if let count = highlightedCount, let range = headline.range(of: String(count)) {
			attributed.addAttribute(.foregroundColor, value: Theme.Color.accent, range: NSRange(range, in: headline))
		}
		self.headlineLabel.attributedStringValue = attributed
	}

	/// Selects the scope chip that was active when Latest was last used.
	///
	/// The View menu's "Show Installed" switch hides installed apps in every scope. With it off, the "Installed" chip
	/// would open to an empty list, so that one case starts on "All" instead.
	private func restoreListFilter() {
		var filter = AppListSettings.shared.listFilter
		if filter == .installed && !AppListSettings.shared.showInstalledUpdates {
			filter = .all
		}

		self.snapshot = self.snapshot.updated(filter: filter)
		self.listFilterControl.selectedFilter = filter
	}

	private func applyListFilter(_ filter: AppListSnapshot.ListFilter) {
		AppListSettings.shared.listFilter = filter
		self.scheduleTableViewUpdate(with: self.snapshot.updated(filter: filter), animated: false)
		self.updateSidebarHeadline()
	}

	/// Builds the empty state view shown when the list has no content.
	private func setupEmptyState() {
		guard let container = self.placeholderLabel.superview else { return }

		let emptyStateView = EmptyStateView()
		emptyStateView.isHidden = true
		emptyStateView.onAction = { [weak self] in
			self?.checkForUpdates()
		}
		container.addSubview(emptyStateView)

		NSLayoutConstraint.activate([
			emptyStateView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
			emptyStateView.topAnchor.constraint(greaterThanOrEqualTo: self.sidebarHeaderView.bottomAnchor, constant: 24),
			emptyStateView.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -20),
			emptyStateView.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 20),
			emptyStateView.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -20)
		])

		self.emptyStateView = emptyStateView
	}

	/// The views of the sidebar in Tab order: search, filters, the empty-state button, then the list.
	var keyViewLoopViews: [NSView] {
		var views: [NSView] = [self.searchField]
		views.append(contentsOf: self.listFilterControl.focusableViews)
		if let button = self.emptyStateView?.actionControl {
			views.append(button)
		}
		views.append(self.tableView)
		return views
	}

	/// Refreshes the visible scan status and the empty state.
	func refreshScanStatus() {
		self.updateTitleAndBatch()
		self.updatePlaceholderVisibility()
	}

    /// Updates the title in the toolbar and the badge of the app icon
    private func updateTitleAndBatch() {
		let count = UpdateCheckCoordinator.shared.appProvider.visibleUpdateCount
		self.updateSidebarHeadline()

		// Update dock badge
		NSApplication.shared.dockTile.badgeLabel = count == 0 ? nil : NumberFormatter().string(from: count as NSNumber)
		
		var statusText = UpdateCheckCoordinator.shared.summaryState.text
		if let lastCheck = AutomationSettings.lastCheckDate, UpdateCheckCoordinator.shared.lastOutcome?.isFailed != true {
			statusText += " · " + ScanStatusFormatter.lastCheckedText(for: lastCheck)
		}
        
		self.scrubber?.reloadData()
		self.view.window?.subtitle = statusText
		(self.view.window?.windowController as? MainWindowController)?.updateUpdateAllToolbarItem()
	}
	
	private func ensureSelection() {
		self.selectApp(at: self.selectedAppIndex)
	}
	
	private enum EntryIdentity: Hashable {
		case app(App.Bundle.Identifier)
		case section(String)

		static func of(_ entry: AppListSnapshot.Entry) -> EntryIdentity {
			switch entry {
			case .app(let app):
				return .app(app.identifier)
			case .section(let section):
				return .section(section.title)
			}
		}
	}

	/// Animates changes made to the apps list.
	private func updateTableView(with oldSnapshot: AppListSnapshot, with newSnapshot: AppListSnapshot) {
		let oldValue = oldSnapshot.entries
		let newValue = newSnapshot.entries
		let oldIdentities = oldValue.map(EntryIdentity.of)
		let newIdentities = newValue.map(EntryIdentity.of)
		let changedPositions = zip(oldIdentities, newIdentities).filter { $0 != $1 }.count + abs(oldIdentities.count - newIdentities.count)

		// Large reorderings are cheaper and safer as one reload than as hundreds of animated row operations.
		if max(oldValue.count, newValue.count) > 500 || changedPositions > 150 {
			self.tableView.reloadData()
			return
		}

		let newIdentitySet = Set(newIdentities)
		var state = oldValue
		var stateIndices = Dictionary(uniqueKeysWithValues: state.enumerated().map { (EntryIdentity.of($0.element), $0.offset) })

		func removeState(at index: Int) {
			let identity = EntryIdentity.of(state.remove(at: index))
			stateIndices.removeValue(forKey: identity)
			for (key, value) in Array(stateIndices) where value > index {
				stateIndices[key] = value - 1
			}
		}

		func insertState(_ entry: AppListSnapshot.Entry, at index: Int) {
			state.insert(entry, at: index)
			for (key, value) in Array(stateIndices) where value >= index {
				stateIndices[key] = value + 1
			}
			stateIndices[EntryIdentity.of(entry)] = index
		}

		func moveState(from index: Int, to destination: Int) {
			let entry = state.remove(at: index)
			stateIndices.removeAll()
			stateIndices = Dictionary(uniqueKeysWithValues: state.enumerated().map { (EntryIdentity.of($0.element), $0.offset) })
			state.insert(entry, at: destination)
			for (key, value) in Array(stateIndices) where value >= destination {
				stateIndices[key] = value + 1
			}
			stateIndices[EntryIdentity.of(entry)] = destination
		}

		self.tableView.beginUpdates()
		var i = 0
		var j = 0

		while i < state.count || j < newValue.count {
			if i < state.count && j < newValue.count && state[i].isSimilar(to: newValue[j]) {
				self.tableView.reloadData(forRowIndexes: IndexSet(integer: i), columnIndexes: IndexSet(integer: 0))
				i += 1
				j += 1
				continue
			}

			if i < state.count && (j >= newValue.count || !newIdentitySet.contains(EntryIdentity.of(state[i]))) {
				self.tableView.removeRows(at: IndexSet(integer: i), withAnimation: [.slideUp, .effectFade])
				removeState(at: i)
				continue
			}

			if j < newValue.count, let index = stateIndices[EntryIdentity.of(newValue[j])] {
				self.tableView.moveRow(at: index, to: i)
				moveState(from: index, to: i)
				i += 1
				j += 1
				continue
			}

			if j < newValue.count {
				self.tableView.insertRows(at: IndexSet(integer: i), withAnimation: [.slideDown, .effectFade])
				insertState(newValue[j], at: i)
				i += 1
				j += 1
			}
		}

		self.tableView.endUpdates()
	}
	
	/// Returns an appropriate title for update actions for the given app.
	private func updateTitle(for app: App) -> String {
		if let externalUpdater = app.externalUpdaterName {
			String(format: NSLocalizedString("ExternalUpdateAction", comment: "Action to update a given app outside of Latest. The placeholder is filled with the name of the external updater. (App Store, App Name)"), externalUpdater)
		} else {
			NSLocalizedString("UpdateAction", comment: "Action to update a given app.")
		}
	}
    
}
