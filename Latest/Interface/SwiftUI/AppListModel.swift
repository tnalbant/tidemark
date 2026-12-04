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
	/// Versions and date behind the row, which the detail pane shows even when the row text stays the same.
	let versionKey: String
	let releaseDate: Date?
	let isIntelOnly: Bool

	init(app: App) {
		self.id = app.identifier
		self.app = app
		self.name = app.name
		self.version = app.localizedVersionInformation?.compact(updateAvailable: app.updateAvailable) ?? ""
		self.date = app.updateAvailable ? app.displayDate : nil
		self.updateAvailable = app.updateAvailable
		self.isIgnored = app.isIgnored
		self.source = app.source
		self.errorText = app.error?.localizedDescription
		self.versionKey = app.releaseNotesCacheKey
		self.releaseDate = app.latestUpdateDate
		self.isIntelOnly = app.isIntelOnly
	}

	static func == (lhs: AppRow, rhs: AppRow) -> Bool {
		lhs.id == rhs.id && lhs.name == rhs.name && lhs.version == rhs.version && lhs.date == rhs.date
			&& lhs.updateAvailable == rhs.updateAvailable && lhs.isIgnored == rhs.isIgnored
			&& lhs.source == rhs.source && lhs.errorText == rhs.errorText
			&& lhs.versionKey == rhs.versionKey && lhs.releaseDate == rhs.releaseDate
			&& lhs.isIntelOnly == rhs.isIntelOnly
	}
}

struct ListSection: Identifiable, Equatable {
	let id: String
	let title: String
	let rows: [AppRow]
	let isUpdates: Bool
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

	var filter: AppListSnapshot.ListFilter {
		didSet {
			AppListSettings.shared.listFilter = self.filter
			self.rebuild()
		}
	}

	var selection: App.Bundle.Identifier? {
		didSet { self.reportSelection() }
	}

	private(set) var sections: [ListSection] = []
	private(set) var emptyState: EmptyState?
	private(set) var isChecking = false
	/// The fraction of apps checked, or nil while the number is unknown or no check runs.
	private(set) var scanProgress: Double?
	private(set) var summary: UpdateSummaryState = .neverChecked
	private(set) var statusText = ""
	private(set) var updatableCount = 0
	var canUpdateAll: Bool { self.updatableCount > 0 }
	/// Incremented to ask the view to focus the search field.
	var searchFocusRequest = 0

	/// Called whenever the status text or the available actions changed.
	@ObservationIgnored var onStatusChange: (() -> Void)?

	/// Called when another app is selected or the selected app's information changed.
	@ObservationIgnored var onSelectionChange: ((App?) -> Void)?

	@ObservationIgnored private var reportedRow: AppRow?
	@ObservationIgnored private let provider: AppProviding
	@ObservationIgnored private let status: () -> ScanStatus
	@ObservationIgnored private var apps: [App] = []
	@ObservationIgnored private var checkedApps = 0
	@ObservationIgnored private var appsToCheck = 0

	init(provider: AppProviding, status: @escaping () -> ScanStatus = { .current() }) {
		self.provider = provider
		self.status = status
		var filter = AppListSettings.shared.listFilter
		if filter == .installed && !AppListSettings.shared.showInstalledUpdates {
			filter = .all
		}
		self.filter = filter
		super.init()
		AppListSettings.shared.add(self) { [weak self] in
			MainActor.assumeIsolated { self?.rebuild() }
		}
		provider.addObserver(self) { [weak self] apps in
			MainActor.assumeIsolated { self?.receive(apps) }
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

	/// Selects the app if the list shows it.
	func select(_ identifier: App.Bundle.Identifier) {
		guard self.rows.contains(where: { $0.id == identifier }) else { return }
		self.selection = identifier
	}

	/// Updates the app if it has an update, otherwise opens it.
	func performPrimaryAction(on app: App) {
		if app.updateAvailable && !app.isUpdating {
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
		for app in self.provider.updatableApps where !app.isUpdating {
			app.performUpdate(isBulkUpdate: true)
		}
	}

	func update(_ app: App) {
		DispatchQueue.main.async { app.performUpdate() }
	}

	func setIgnored(_ ignored: Bool, for app: App) {
		self.provider.setIgnoredState(ignored, for: app)
	}

	func skipVersion(of app: App) {
		SkippedVersions.skip(app.remoteVersion, for: app.bundleIdentifier)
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
		case .emptyFilter:
			self.filter = .all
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
		let snapshot = AppListSnapshot(withApps: self.apps, filterQuery: query, filter: self.filter)

		var sections = [ListSection]()
		var header: AppListSnapshot.Section?
		var rows = [AppRow]()
		func closeSection() {
			guard let header, let first = rows.first else { return }
			sections.append(ListSection(id: header.title, title: header.title, rows: rows, isUpdates: first.updateAvailable && !first.isIgnored))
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
		if let selection = self.selection, !sections.contains(where: { $0.rows.contains { $0.id == selection } }) {
			self.selection = nil
		}

		let status = self.status()
		self.isChecking = status.isChecking
		self.summary = status.summary
		var text = status.summary.text
		if let lastCheck = status.lastCheck, status.lastOutcome?.isFailed != true {
			text += " · " + ScanStatusFormatter.lastCheckedText(for: lastCheck)
		}
		self.statusText = text
		self.updatableCount = self.provider.updatableApps.count
		self.emptyState = sections.isEmpty ? self.resolveEmptyState(query: query, status: status) : nil
		self.reportSelection()
		self.onStatusChange?()
	}

	private var rows: [AppRow] { self.sections.flatMap(\.rows) }

	private func reportSelection() {
		let row = self.rows.first { $0.id == self.selection }
		guard row != self.reportedRow else { return }
		self.reportedRow = row
		self.onSelectionChange?(row?.app)
	}

	private func resolveEmptyState(query: String?, status: ScanStatus) -> EmptyState {
		let settings = AppListSettings.shared
		let hiddenApps = self.apps.filter { $0.updateAvailable && !$0.isIgnored && !$0.isVersionSkipped && !$0.isVisible(with: settings) }
		var hiddenUpdates: (count: Int, reason: HiddenUpdatesReason)?
		if !hiddenApps.isEmpty {
			hiddenUpdates = (hiddenApps.count, HiddenUpdatesReason(
				limitedSupport: hiddenApps.contains { !settings.includeAppsWithLimitedSupport && $0.source.supportState == .limited },
				unsupported: hiddenApps.contains { !settings.includeUnsupportedApps && !$0.supported }
			))
		}
		let hasAppsInOtherFilters = self.filter != .all && !AppListSnapshot(withApps: self.apps, filterQuery: nil, filter: .all).entries.isEmpty
		return EmptyState.resolve(query: query, filter: self.filter, hasAppsInOtherFilters: hasAppsInOtherFilters, isChecking: status.isChecking, hiddenUpdates: hiddenUpdates, lastOutcome: status.lastOutcome, lastCheck: status.lastCheck)
	}
}
