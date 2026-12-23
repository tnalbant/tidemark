//
//  AppListModel.swift
//  Latest
//

import AppKit
import Observation

/// What one row of the list shows. `App` compares by identifier and version only, so rows compare their content.
struct AppRow: Identifiable, Equatable {
	let id: App.Bundle.Identifier
	let app: App
	let name: String
	let version: String
	let date: Date?
	let updateAvailable: Bool
	let isIgnored: Bool
	let source: App.Source
	let errorText: String?
	let checkFailed: Bool
	/// What the row says next to the version when there is no update: why a check failed, what the catalog has, or that nothing checks the app.
	let note: String?
	/// Versions and date behind the row, which the detail pane shows even when the row text stays the same.
	let versionKey: String
	let releaseDate: Date?
	let isIntelOnly: Bool
	/// When the snoozed update comes back, `nil` if the row's update is not snoozed.
	let snoozedUntil: Date?

	init(app: App) {
		self.id = app.identifier
		self.app = app
		self.name = app.name
		let isSkipped = app.updateAvailable && app.isVersionSkipped
		// A skipped version is no update for the row.
		let updateAvailable = app.updateAvailable && !isSkipped
		self.version = app.localizedVersionInformation?.compact(updateAvailable: updateAvailable) ?? ""
		self.snoozedUntil = updateAvailable && !app.isIgnored ? app.snoozedUntil : nil
		self.date = updateAvailable && self.snoozedUntil == nil ? app.displayDate : nil
		self.updateAvailable = updateAvailable
		self.isIgnored = app.isIgnored
		self.source = app.source
		self.checkFailed = app.checkFailed
		if app.isUnchecked || app.catalogHint != nil {
			self.errorText = nil
		} else {
			self.errorText = app.error?.localizedDescription
		}
		if isSkipped {
			self.note = String(format: NSLocalizedString("SkippedVersionNote", value: "%@ skipped", comment: "Shown next to the version of an app whose new version the user skipped. The placeholder is the skipped version. Keep it short."), app.remoteVersion.map(UpdateLog.versionString(_:)) ?? "")
		} else if app.checkFailed {
			self.note = self.errorText
		} else if let version = app.catalogVersion {
			self.note = String(format: NSLocalizedString("CatalogVersionNote", value: "Catalog: %@", comment: "Shown next to the version of an app that is probably outdated. The placeholder is the version in the Homebrew catalog. Keep it short."), version)
		} else if app.isUnchecked {
			self.note = NSLocalizedString("VersionNotChecked", value: "Not checked", comment: "Note in the version card for apps Latest cannot check, e.g. Mac App Store apps.")
		} else {
			self.note = nil
		}
		self.versionKey = app.releaseNotesCacheKey
		self.releaseDate = app.latestUpdateDate
		self.isIntelOnly = app.isIntelOnly
	}

	static func == (lhs: AppRow, rhs: AppRow) -> Bool {
		lhs.id == rhs.id && lhs.name == rhs.name && lhs.version == rhs.version && lhs.date == rhs.date
			&& lhs.updateAvailable == rhs.updateAvailable && lhs.isIgnored == rhs.isIgnored
			&& lhs.source == rhs.source && lhs.errorText == rhs.errorText && lhs.checkFailed == rhs.checkFailed && lhs.note == rhs.note
			&& lhs.versionKey == rhs.versionKey && lhs.releaseDate == rhs.releaseDate
			&& lhs.isIntelOnly == rhs.isIntelOnly && lhs.snoozedUntil == rhs.snoozedUntil
	}
}

struct ListSection: Identifiable, Equatable {
	let kind: AppListSnapshot.Section.Kind
	let rows: [AppRow]

	var id: String { self.kind.rawValue }
	var title: String { self.kind.title }
	/// Whether the section holds updates that wait for the user.
	var isUpdates: Bool { self.kind.isUpdates }
	/// Whether the section holds the apps whose check failed.
	var isFailed: Bool { self.kind == .failed }
}

/// The state of the app list, bridging the data store and the settings to the views.
@MainActor @Observable
final class AppListModel: NSObject, Observer {
	/// The part of the update check the list reports.
	struct ScanStatus {
		var isChecking: Bool
		var lastOutcome: UpdateCheckOutcome?
		var lastCheck: Date?
		var summary: UpdateSummaryState

		static func current() -> ScanStatus {
			let coordinator = UpdateCheckCoordinator.shared
			return ScanStatus(isChecking: coordinator.isChecking, lastOutcome: coordinator.lastOutcome, lastCheck: AutomationSettings.lastCheckDate, summary: coordinator.summaryState)
		}
	}

	nonisolated let id = UUID()

	var query: String = "" {
		didSet { self.rebuild() }
	}

	/// The groups the user opened.
	private var expandedKinds: Set<AppListSnapshot.Section.Kind>

	/// The identifiers of all selected rows, which the list binds to.
	var selectedIDs: Set<App.Bundle.Identifier> = [] {
		didSet {
			guard self.selectedIDs != oldValue else { return }
			self.refreshSelectedUpdatable()
			self.reportSelection()
		}
	}

	/// The selected app when exactly one row is selected.
	var selection: App.Bundle.Identifier? {
		get { self.selectedIDs.count == 1 ? self.selectedIDs.first : nil }
		set {
			let identifiers: Set<App.Bundle.Identifier> = newValue.map { [$0] } ?? []
			if identifiers != self.selectedIDs {
				self.selectedIDs = identifiers
			}
		}
	}

	private(set) var sections: [ListSection] = []
	private(set) var emptyState: EmptyState?
	private(set) var isChecking = false
	/// The fraction of apps checked, or nil while the number is unknown or no check runs.
	private(set) var scanProgress: Double?
	private(set) var summary: UpdateSummaryState = .neverChecked
	private(set) var statusText = ""
	/// The large title above the list: how many updates wait, or that there are none.
	private(set) var title = ""
	/// The line below the title: when the last check was, or what is wrong.
	private(set) var subtitle = ""
	/// The numbers behind the status, shown while no app is selected.
	private(set) var overview = ListOverview()
	private(set) var updatableCount = 0
	/// How many apps have an update the user has not put aside, whoever installs it.
	private(set) var pendingUpdateCount = 0
	var canUpdateAll: Bool { self.updatableCount > 0 }
	/// How many visible apps have an update that is installed in the App Store.
	private(set) var appStoreUpdateCount = 0
	/// How many updates are running or waiting for their turn.
	private(set) var runningUpdateCount = 0
	/// The selected apps "Update Selected" would update.
	private(set) var selectedUpdatableApps: [App] = []
	var selectedUpdatableCount: Int { self.selectedUpdatableApps.count }
	var selectedCount: Int { self.selectedIDs.count }
	var canUpdateSelected: Bool { self.selectedCount >= 2 && self.selectedUpdatableCount > 0 }
	/// Incremented to ask the view to focus the search field.
	var searchFocusRequest = 0

	/// Called whenever the status text or the available actions changed.
	@ObservationIgnored var onStatusChange: (() -> Void)?

	/// Called when another app is selected or the selected app's information changed.
	@ObservationIgnored var onSelectionChange: ((App?) -> Void)?

	/// Called when two or more apps are selected, with the number of selected apps and how many of them can be updated.
	@ObservationIgnored var onMultipleSelectionChange: ((Int, Int) -> Void)?

	@ObservationIgnored private var reportedRow: AppRow?
	@ObservationIgnored private var reportedMultiple: DetailModel.MultipleSelection?
	@ObservationIgnored private let provider: AppProviding
	@ObservationIgnored private let status: () -> ScanStatus
	@ObservationIgnored private var apps: [App] = []
	@ObservationIgnored private let starter: UpdateStarter
	@ObservationIgnored private var queueObservation: NSKeyValueObservation?
	@ObservationIgnored private var checkedApps = 0
	@ObservationIgnored private var appsToCheck = 0

	init(provider: AppProviding, starter: UpdateStarter = .shared, status: @escaping () -> ScanStatus = { .current() }) {
		self.starter = starter
		self.provider = provider
		self.status = status
		self.expandedKinds = AppListSettings.shared.expandedSections
		super.init()
		AppListSettings.shared.add(self) { [weak self] in
			MainActor.assumeIsolated { self?.rebuild() }
		}
		provider.addObserver(self) { [weak self] apps in
			MainActor.assumeIsolated { self?.receive(apps) }
		}
		self.queueObservation = UpdateQueue.shared.observe(\.operationCount) { [weak self] _, _ in
			DispatchQueue.main.async {
				let count = UpdateQueue.shared.operationCount
				if self?.runningUpdateCount != count { self?.runningUpdateCount = count }
			}
		}
		self.rebuild()
	}

	var selectedApp: App? {
		guard let selection = self.selection else { return nil }
		return self.sections.lazy.flatMap(\.rows).first { $0.id == selection }?.app
	}

	// MARK: - Input

	func receive(_ apps: [App]) {
		self.apps = apps
		self.rebuild()
	}

	func scanStarted() {
		self.scanProgress = nil
		self.refresh()
	}

	func scanCounting(_ total: Int) {
		self.checkedApps = 0
		self.appsToCheck = max(1, total)
		self.scanProgress = 0
	}

	func scanAdvanced() {
		guard self.appsToCheck > 0 else { return }
		self.checkedApps += 1
		self.scanProgress = min(Double(self.checkedApps) / Double(self.appsToCheck), 1)
	}

	func scanFinished() {
		self.appsToCheck = 0
		self.scanProgress = nil
		self.refresh()
	}

	/// Rereads the status of the update check.
	func refresh() {
		self.rebuild()
	}

	// MARK: - Selection

	/// Selects the app if the list has it, and opens its group.
	func select(_ identifier: App.Bundle.Identifier) {
		guard let section = self.sections.first(where: { $0.rows.contains { $0.id == identifier } }) else { return }
		if !self.isExpanded(section.kind) { self.toggle(section.kind) }
		self.selection = identifier
	}

	// MARK: - Groups

	/// Whether the apps of the group are listed. A search looks into every group.
	func isExpanded(_ kind: AppListSnapshot.Section.Kind) -> Bool {
		return !kind.isCollapsible || !self.query.isEmpty || self.expandedKinds.contains(kind)
	}

	/// Opens or closes the group.
	func toggle(_ kind: AppListSnapshot.Section.Kind) {
		guard kind.isCollapsible else { return }
		self.expandedKinds.formSymmetricDifference([kind])
		AppListSettings.shared.expandedSections = self.expandedKinds
	}

	/// Updates the app if it has an update, otherwise opens it.
	func performPrimaryAction(on app: App) {
		if app.updateAvailable && !app.isUpdating && !app.isSnoozed && !app.isVersionSkipped {
			self.update(app)
		} else {
			self.open(app)
		}
	}

	// MARK: - Commands

	func checkForUpdates() {
		UpdateCheckCoordinator.shared.run()
	}

	func updateAll() {
		self.starter.update(self.provider.updatableApps)
	}

	/// Whether updates run or wait that can still be stopped.
	var canCancelAll: Bool { self.runningUpdateCount + self.starter.waitingCount > 1 }

	/// Stops every update that has not started to replace its app yet.
	func cancelAll() {
		self.starter.cancelAllWaiting()
		UpdateQueue.shared.cancelCancellableUpdates()
	}

	/// Opens the App Store's updates page, where its apps are updated.
	func openAppStoreUpdates() {
		AppStoreAutoUpdate.openUpdatesPage()
	}

	/// Updates the selected apps that have an update Tidemark can install.
	func updateSelected() {
		self.starter.update(self.selectedUpdatableApps)
	}

	/// The apps among the identifiers that have an update Tidemark can install.
	func updatableApps(in identifiers: Set<App.Bundle.Identifier>) -> [App] {
		self.provider.updatableApps.filter { identifiers.contains($0.identifier) && !$0.isUpdating }
	}

	func update(_ identifiers: Set<App.Bundle.Identifier>) {
		self.starter.update(self.updatableApps(in: identifiers))
	}

	func setIgnored(_ ignored: Bool, for identifiers: Set<App.Bundle.Identifier>) {
		for app in self.apps where identifiers.contains(app.identifier) {
			self.provider.setIgnoredState(ignored, for: app)
		}
	}

	func update(_ app: App) {
		// The question about an open app must not run inside the event that asked for the update.
		DispatchQueue.main.async { self.starter.update(app) }
	}

	func setIgnored(_ ignored: Bool, for app: App) {
		self.provider.setIgnoredState(ignored, for: app)
	}

	/// Hides the available updates of the apps for the duration. Apps without a pending update are left out.
	func snooze(_ identifiers: Set<App.Bundle.Identifier>, for duration: SnoozedUpdates.Duration) {
		let end = duration.end()
		for app in self.apps where identifiers.contains(app.identifier) && app.canSnooze {
			SnoozedUpdates.snooze(app.bundleIdentifier, until: end)
		}
		self.rebuild()
	}

	func snooze(_ app: App, for duration: SnoozedUpdates.Duration) {
		self.snooze([app.identifier], for: duration)
	}

	/// Brings the snoozed updates of the apps back.
	func cancelSnooze(for identifiers: Set<App.Bundle.Identifier>) {
		for app in self.apps where identifiers.contains(app.identifier) && app.isSnoozed {
			SnoozedUpdates.cancel(app.bundleIdentifier)
		}
		self.rebuild()
	}

	func cancelSnooze(for app: App) {
		self.cancelSnooze(for: [app.identifier])
	}

	/// Whether any of the apps can be snoozed.
	func canSnooze(_ identifiers: Set<App.Bundle.Identifier>) -> Bool {
		return self.apps.contains { identifiers.contains($0.identifier) && $0.canSnooze }
	}

	/// Whether any of the apps has a snoozed update.
	func hasSnoozed(in identifiers: Set<App.Bundle.Identifier>) -> Bool {
		return self.apps.contains { identifiers.contains($0.identifier) && $0.isSnoozed && $0.updateAvailable && !$0.isIgnored }
	}

	func skipVersion(of app: App) {
		SkippedVersions.skip(app.remoteVersion, for: app.bundleIdentifier)
		self.rebuild()
	}

	/// Offers the skipped version of the app again.
	func unskipVersion(of app: App) {
		SkippedVersions.reset(for: app.bundleIdentifier)
		self.rebuild()
	}

	func open(_ app: App) {
		app.open()
	}

	func reveal(_ app: App) {
		app.showInFinder()
	}

	/// Runs the action of the current empty state.
	func performEmptyStateAction() {
		switch self.emptyState {
		case .noSearchResults:
			self.query = ""
		case .hiddenUpdates(_, let reason):
			if reason.limitedSupport {
				AppListSettings.shared.includeAppsWithLimitedSupport = true
			}
			if reason.unsupported {
				AppListSettings.shared.includeUnsupportedApps = true
			}
		case .checking, nil:
			break
		default:
			self.checkForUpdates()
		}
	}

	// MARK: - State

	private func rebuild() {
		let query = self.query.isEmpty ? nil : self.query
		let snapshot = AppListSnapshot(withApps: self.apps, filterQuery: query)

		var sections = [ListSection]()
		var header: AppListSnapshot.Section?
		var rows = [AppRow]()
		func closeSection() {
			guard let header, !rows.isEmpty else { return }
			sections.append(ListSection(kind: header.kind, rows: rows))
			rows = []
		}
		for entry in snapshot.entries {
			switch entry {
			case .section(let section):
				closeSection()
				header = section
			case .app(let app):
				rows.append(AppRow(app: app))
			}
		}
		closeSection()
		if sections != self.sections {
			self.sections = sections
		}
		let visible = Set(sections.lazy.flatMap(\.rows).map(\.id))
		let remaining = self.selectedIDs.intersection(visible)
		if remaining != self.selectedIDs {
			self.selectedIDs = remaining
		}

		let status = self.status()
		self.isChecking = status.isChecking
		self.summary = status.summary
		var text = status.summary.text
		if let note = status.summary.outdatedNote(for: self.apps.reduce(0) { $1.isProbablyOutdated && !$1.isIgnored ? $0 + 1 : $0 }) {
			text += " · " + note
		}
		if let note = status.summary.failureNote(for: status.lastOutcome) {
			text += " · " + note
		}
		if let lastCheck = status.lastCheck, status.lastOutcome?.isFailed != true {
			text += " · " + ScanStatusFormatter.lastCheckedText(for: lastCheck)
		}
		self.statusText = text
		(self.title, self.subtitle) = Self.titles(for: status, updateCount: self.provider.visibleUpdateCount)
		self.updatableCount = self.provider.updatableApps.count
		self.pendingUpdateCount = self.provider.appsWithUpdates.count
		self.appStoreUpdateCount = AppStoreAutoUpdate.appsWithUpdates(in: self.provider).count
		self.refreshSelectedUpdatable()
		self.rebuildOverview(status: status)
		self.emptyState = sections.isEmpty ? self.resolveEmptyState(query: query, status: status) : nil
		self.reportSelection()
		self.onStatusChange?()
	}

	/// The title and the line below it.
	///
	/// Known updates stay in the title while a check runs. What is not known, or went wrong, is said in the second line.
	static func titles(for status: ScanStatus, updateCount: Int) -> (title: String, subtitle: String) {
		let lastCheck = status.lastOutcome?.isFailed == true ? nil : status.lastCheck.map { ScanStatusFormatter.lastCheckedText(for: $0) }
		let title: String
		var subtitle = lastCheck ?? status.summary.text
		switch status.summary {
		case _ where updateCount == 1:
			title = NSLocalizedString("SidebarOneUpdate", value: "1 update", comment: "Large title above the app list when one update is available.")
		case _ where updateCount > 1:
			title = String(format: NSLocalizedString("SidebarUpdateCount", value: "%d updates", comment: "Large title above the app list. The placeholder is the number of available updates, which is at least 2."), updateCount)
		case .upToDate:
			title = NSLocalizedString("EverythingUpToDateTitle", value: "Everything is up to date", comment: "Empty state title when no updates are available.")
		case .noUpdates:
			title = NSLocalizedString("NoUpdatesFoundStatus", value: "No updates found", comment: "Status when no updates were found, but some apps are probably outdated.")
		case .checking, .neverChecked, .updatesAvailable, .hiddenUpdates, .partial, .failed, .nothingToCheck:
			title = NSLocalizedString("SidebarTitle", value: "Updates", comment: "Large title above the app list.")
			subtitle = status.summary.text
		}
		return (title, status.isChecking ? status.summary.text : subtitle)
	}

	private func rebuildOverview(status: ScanStatus) {
		var overview = ListOverview(headline: status.summary.text, isChecking: status.isChecking)
		if let lastCheck = status.lastCheck, status.lastOutcome?.isFailed != true {
			overview.lastCheck = ScanStatusFormatter.lastCheckedText(for: lastCheck)
		}
		overview.updatable = self.updatableCount
		overview.appStore = self.appStoreUpdateCount
		overview.other = max(0, self.pendingUpdateCount - self.updatableCount - self.appStoreUpdateCount)
		for app in self.apps where !app.isIgnored {
			if app.isProbablyOutdated { overview.probablyOutdated += 1 }
			if app.checkFailed { overview.failed += 1 }
			if app.isUnchecked { overview.unchecked += 1 }
		}
		if overview != self.overview { self.overview = overview }
	}

	private var rows: [AppRow] { self.sections.flatMap(\.rows) }

	private func refreshSelectedUpdatable() {
		let apps = self.updatableApps(in: self.selectedIDs)
		if apps.map(\.identifier) != self.selectedUpdatableApps.map(\.identifier) {
			self.selectedUpdatableApps = apps
		}
	}

	private func reportSelection() {
		if self.selectedIDs.count >= 2 {
			let multiple = DetailModel.MultipleSelection(count: self.selectedIDs.count, updatableCount: self.selectedUpdatableCount)
			guard multiple != self.reportedMultiple else { return }
			self.reportedMultiple = multiple
			self.reportedRow = nil
			self.onMultipleSelectionChange?(multiple.count, multiple.updatableCount)
			return
		}
		let row = self.rows.first { $0.id == self.selection }
		let wasMultiple = self.reportedMultiple != nil
		self.reportedMultiple = nil
		guard wasMultiple || row != self.reportedRow else { return }
		self.reportedRow = row
		self.onSelectionChange?(row?.app)
	}

	private func resolveEmptyState(query: String?, status: ScanStatus) -> EmptyState {
		let settings = AppListSettings.shared
		let hiddenApps = self.apps.filter { $0.isPendingUpdate && !$0.isVisible(with: settings) }
		var hiddenUpdates: (count: Int, reason: HiddenUpdatesReason)?
		if !hiddenApps.isEmpty {
			hiddenUpdates = (hiddenApps.count, HiddenUpdatesReason(
				limitedSupport: hiddenApps.contains { !settings.includeAppsWithLimitedSupport && $0.source.supportState == .limited },
				unsupported: hiddenApps.contains { !settings.includeUnsupportedApps && !$0.supported }
			))
		}
		return EmptyState.resolve(query: query, isChecking: status.isChecking, hiddenUpdates: hiddenUpdates, lastOutcome: status.lastOutcome, lastCheck: status.lastCheck)
	}
}
