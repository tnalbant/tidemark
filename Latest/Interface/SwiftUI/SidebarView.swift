//
//  SidebarView.swift
//  Latest
//

import SwiftUI

struct SidebarView: View {
	@Bindable var model: AppListModel
	@FocusState private var focus: Field?
	@State private var didFocusList = false
	@State private var showsUpdateLog = false

	private enum Field {
		case search, list
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			self.header
			self.searchField
			self.filterPicker
			self.actionBar
			if let state = self.model.emptyState {
				EmptyListView(state: state) { self.model.performEmptyStateAction() }
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				self.list
			}
		}
		.padding(.top, 4)
		.defaultFocus(self.$focus, .list)
		.tint(Color(nsColor: Theme.Color.accent))
		.onChange(of: self.model.searchFocusRequest) { self.focus = .search }
	}

	private var header: some View {
		HStack(spacing: 8) {
			Text(NSLocalizedString("SidebarTitle", value: "Updates", comment: "Large title above the app list."))
				.font(.system(size: 26, weight: .bold))
				.lineLimit(1)
				.minimumScaleFactor(0.7)
				.accessibilityAddTraits(.isHeader)
			Spacer(minLength: 4)
			if self.model.isChecking {
				Group {
					if let progress = self.model.scanProgress {
						ProgressView(value: progress)
					} else {
						ProgressView()
					}
				}
				.progressViewStyle(.circular)
				.controlSize(.small)
				.accessibilityLabel(self.model.summary.text)
			}
			Button { self.showsUpdateLog = true } label: {
				Image(systemName: "clock.arrow.circlepath")
					.font(.system(size: 13, weight: .semibold))
					.frame(width: 18, height: 18)
			}
			.buttonStyle(.glass)
			.buttonBorderShape(.circle)
			.help(NSLocalizedString("UpdateHistoryButton", value: "Update History", comment: "Tool tip and accessibility label of the button that opens the update history."))
			.accessibilityLabel(NSLocalizedString("UpdateHistoryButton", value: "Update History", comment: "Tool tip and accessibility label of the button that opens the update history."))
			.sheet(isPresented: self.$showsUpdateLog) { UpdateLogView() }
			Button { self.model.checkForUpdates() } label: {
				Image(systemName: "arrow.clockwise")
					.font(.system(size: 13, weight: .semibold))
					.frame(width: 18, height: 18)
			}
			.buttonStyle(.glass)
			.buttonBorderShape(.circle)
			.disabled(self.model.isChecking)
			.help(NSLocalizedString("CheckForUpdatesToolbarItemToolTip", value: "Check for Updates", comment: "Tool tip of a toolbar button that checks for updates"))
			.accessibilityLabel(NSLocalizedString("CheckForUpdatesToolbarItemToolTip", value: "Check for Updates", comment: "Tool tip of a toolbar button that checks for updates"))
		}
		.padding(.horizontal, 16)
	}

	private var searchField: some View {
		HStack(spacing: 6) {
			Image(systemName: "magnifyingglass")
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			TextField(NSLocalizedString("SearchFieldAccessibilityLabel", value: "Search apps", comment: "Accessibility label of the search field above the app list."), text: self.$model.query)
				.textFieldStyle(.plain)
				.focused(self.$focus, equals: .search)
				.onExitCommand {
					self.model.query = ""
					self.focus = .list
				}
				.accessibilityHint(NSLocalizedString("SearchFieldAccessibilityHelp", value: "Type an app name to filter the list.", comment: "Accessibility help of the search field above the app list."))
			if !self.model.query.isEmpty {
				Button { self.model.query = "" } label: {
					Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(NSLocalizedString("ClearSearchAction", value: "Clear Search", comment: "Button on the empty search screen that clears the search text."))
			}
		}
		.padding(.horizontal, 11)
		.padding(.vertical, 7)
		.background(.quaternary.opacity(0.6), in: .capsule)
		.padding(.horizontal, 14)
	}

	private var filterPicker: some View {
		Picker(NSLocalizedString("ListFilterAccessibilityLabel", value: "Show apps", comment: "Accessible name of the sidebar list filter."), selection: self.$model.filter) {
			ForEach(AppListSnapshot.ListFilter.allCases, id: \.self) { filter in
				Text(filter.title).tag(filter)
			}
		}
		.pickerStyle(.segmented)
		.labelsHidden()
		.controlSize(.large)
		.padding(.horizontal, 14)
	}

	private var list: some View {
		ScrollViewReader { proxy in
			List(selection: self.$model.selectedIDs) {
				ForEach(self.model.sections) { section in
					Section {
						ForEach(section.rows) { row in
							self.row(row, in: section)
						}
					} header: {
						self.header(of: section)
					}
				}
			}
			.listStyle(.plain)
			.scrollContentBackground(.hidden)
			.environment(\.defaultMinListRowHeight, 46)
			.focused(self.$focus, equals: .list)
			.onAppear {
				// AppKit hands the first text field the keyboard when the window opens; the list should have it,
				// once, unless the user is already searching.
				guard !self.didFocusList, self.model.query.isEmpty else { return }
				self.didFocusList = true
				DispatchQueue.main.async { self.focus = .list }
			}
			.onKeyPress(.return) {
				if self.model.canUpdateSelected {
					self.model.updateSelected()
					return .handled
				}
				guard let app = self.model.selectedApp else { return .ignored }
				self.model.performPrimaryAction(on: app)
				return .handled
			}
			.contextMenu(forSelectionType: App.Bundle.Identifier.self) { identifiers in
				if identifiers.count > 1 {
					self.menu(forSeveral: identifiers)
				} else if let app = self.app(for: identifiers.first) {
					self.menu(for: app)
				}
			} primaryAction: { identifiers in
				if identifiers.count > 1 {
					self.model.update(identifiers)
				} else if let app = self.app(for: identifiers.first) {
					self.model.performPrimaryAction(on: app)
				}
			}
			.onChange(of: self.model.selectedIDs) {
				if self.model.selectedCount == 1, let selection = self.model.selection {
					proxy.scrollTo(selection)
				}
			}
		}
	}

	private func header(of section: ListSection) -> some View {
		HStack(spacing: 10) {
			Text("\(section.title) · \(section.rows.count)")
				.lineLimit(1)
			Spacer(minLength: 4)
			if section.isFailed {
				Button(NSLocalizedString("RetryCheckAction", value: "Try Again", comment: "Button next to the apps that could not be checked. It checks for updates again.")) { self.model.checkForUpdates() }
					.buttonStyle(.plain)
					.foregroundStyle(Color(nsColor: Theme.Color.accentText))
					.lineLimit(1)
					.fixedSize()
					.disabled(self.model.isChecking)
			}
		}
		.font(.system(size: 11.5, weight: .semibold))
	}

	// MARK: - Action bar

	/// The commands for several apps at once. It is only there when there is something to do.
	@ViewBuilder private var actionBar: some View {
		if self.model.canCancelAll || self.model.canUpdateSelected || self.model.canUpdateAll || self.model.appStoreUpdateCount > 0 {
			ViewThatFits(in: .horizontal) {
				self.actionButtons(shortTitles: false)
				self.actionButtons(shortTitles: true)
			}
			.padding(.horizontal, 14)
		}
	}

	private func actionButtons(shortTitles: Bool) -> some View {
		HStack(spacing: 8) {
			if self.model.canCancelAll {
				BarButton(title: NSLocalizedString("CancelAllUpdatesAction", value: "Cancel All", comment: "Button that cancels all running and waiting updates."), isProminent: false) { self.model.cancelAll() }
					.help(NSLocalizedString("CancelAllUpdatesHelp", value: "Stops all updates that are not being installed yet", comment: "Tool tip of the button that cancels all updates."))
			}
			if self.model.canUpdateSelected {
				BarButton(title: self.updateSelectedTitle(self.model.selectedUpdatableCount, short: shortTitles), isProminent: true) { DispatchQueue.main.async { self.model.updateSelected() } }
					.help(NSLocalizedString("UpdateSelectedToolTip", value: "Update only the selected apps", comment: "Tool tip of the button that updates only the selected apps."))
			} else if self.model.canUpdateAll {
				BarButton(title: shortTitles ? self.shortUpdateAllTitle : self.updateAllTitle, isProminent: true) { DispatchQueue.main.async { self.model.updateAll() } }
					.help(NSLocalizedString("UpdateAllToolbarItemToolTip", value: "Update all Apps", comment: "Tool tip of a toolbar button that performs updates for all apps with update available"))
			}
			if self.model.appStoreUpdateCount > 0 {
				BarButton(title: self.appStoreUpdatesTitle(short: true), isProminent: false) { self.model.openAppStoreUpdates() }
					.help(NSLocalizedString("AppStoreUpdatesToolTip", value: "Open the updates page of the App Store, where these apps are updated", comment: "Tool tip of the button that opens the App Store's updates page."))
			}
		}
	}

	private func appStoreUpdatesTitle(short: Bool) -> String {
		let count = self.model.appStoreUpdateCount
		if short {
			return String(format: NSLocalizedString("AppStoreUpdatesShortCount", value: "App Store (%d)", comment: "Short title of the button that opens the App Store's updates page in a narrow sidebar. The placeholder is the number of App Store updates."), count)
		}
		return String(format: NSLocalizedString("AppStoreUpdatesCount", value: "Update in App Store (%d)", comment: "Button that opens the App Store's updates page. The placeholder is the number of App Store updates."), count)
	}

	private var shortUpdateAllTitle: String {
		String(format: NSLocalizedString("UpdateAllShortCount", value: "All (%d)", comment: "Short title of the Update All button in a narrow sidebar. The placeholder is the number of apps."), self.model.updatableCount)
	}

	private func updateSelectedTitle(_ count: Int, short: Bool = false) -> String {
		if short {
			return String(format: NSLocalizedString("UpdateSelectedShortCount", value: "Selected (%d)", comment: "Short title of the Update Selected button in a narrow sidebar. The placeholder is the number of apps that can be updated."), count)
		}
		return String(format: NSLocalizedString("UpdateSelectedCount", value: "Update Selected (%d)", comment: "Button that updates only the selected apps. The placeholder is the number of apps that can be updated."), count)
	}

	private var updateAllTitle: String {
		if self.model.updatableCount >= self.model.pendingUpdateCount {
			return String(format: NSLocalizedString("MenuBarUpdateAllCount", value: "Update All (%d)", comment: "Menu bar action to update all apps. The placeholder is the number of apps."), self.model.updatableCount)
		}
		return String(format: NSLocalizedString("UpdateSomeAppsCount", value: "Update %d Apps", comment: "Toolbar button title shown when only some apps can be updated inside Latest. The placeholder is the number of apps."), self.model.updatableCount)
	}

	private func row(_ row: AppRow, in section: ListSection) -> some View {
		let isSelected = self.model.selectedIDs.contains(row.id)
		let isFirst = section.rows.first?.id == row.id && !isSelected
		let isLast = section.rows.last?.id == row.id
		let shape = UnevenRoundedRectangle(topLeadingRadius: isFirst ? 14 : 0, bottomLeadingRadius: isLast && !isSelected ? 14 : 0, bottomTrailingRadius: isLast && !isSelected ? 14 : 0, topTrailingRadius: isFirst ? 14 : 0)
		return AppRowView(row: row, query: self.model.query)
			.tag(row.id)
			.id(row.id)
			.listRowSeparator(isLast ? .hidden : .visible, edges: .bottom)
			.listRowSeparator(.hidden, edges: .top)
			// The selected row paints a soft tint over the whole system highlight; the row text has
			// fixed colors that stay readable on it.
			.listRowBackground(
				shape.fill(Color(nsColor: Theme.Color.surface).opacity(isSelected ? 1 : 0.75))
					.overlay(shape.fill(Color(nsColor: Theme.Color.accentSoft)).opacity(isSelected ? 1 : 0))
					.padding(.horizontal, isSelected ? 0 : 8)
					.padding(.vertical, isSelected ? -3 : 0)
			)
			.listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
			.swipeActions(edge: .leading) {
				Button(NSLocalizedString("OpenAction", comment: "Action to open a given app."), systemImage: "arrow.up.forward.app") { self.model.open(row.app) }
				Button(NSLocalizedString("RevealAction", comment: "Revea in Finder Row action"), systemImage: "finder") { self.model.reveal(row.app) }
					.tint(.gray)
			}
			.swipeActions(edge: .trailing) {
				if row.updateAvailable && row.snoozedUntil == nil && !row.app.isUpdating {
					Button(row.app.updateTitle, systemImage: "square.and.arrow.down") { self.model.update(row.app) }
				}
			}
	}

	private func app(for identifier: App.Bundle.Identifier?) -> App? {
		self.model.sections.lazy.flatMap(\.rows).first { $0.id == identifier }?.app
	}

	@ViewBuilder private func menu(forSeveral identifiers: Set<App.Bundle.Identifier>) -> some View {
		let updatable = self.model.updatableApps(in: identifiers).count
		if updatable > 0 {
			Button(self.updateSelectedTitle(updatable)) { self.model.update(identifiers) }
		}
		if self.model.canSnooze(identifiers) {
			Menu(SnoozeText.snooze) {
				ForEach(SnoozedUpdates.Duration.allCases, id: \.self) { duration in
					Button(duration.title) { self.model.snooze(identifiers, for: duration) }
				}
			}
		}
		if self.model.hasSnoozed(in: identifiers) {
			Button(SnoozeText.cancel) { self.model.cancelSnooze(for: identifiers) }
		}
		Button(MenuTitle.ignore) { self.model.setIgnored(true, for: identifiers) }
		Divider()
	}

	@ViewBuilder private func menu(for app: App) -> some View {
		if app.updateAvailable && !app.isUpdating {
			Button(app.updateTitle) { self.model.update(app) }
		}
		if app.isIgnored {
			Button(MenuTitle.unignore) { self.model.setIgnored(false, for: app) }
		} else {
			Button(MenuTitle.ignore) { self.model.setIgnored(true, for: app) }
		}
		if app.updateAvailable && app.isVersionSkipped {
			Button(MenuTitle.unskip) { self.model.unskipVersion(of: app) }
		} else if app.updateAvailable {
			Button(MenuTitle.skip) { self.model.skipVersion(of: app) }
		}
		if app.canSnooze {
			Menu(SnoozeText.snooze) {
				ForEach(SnoozedUpdates.Duration.allCases, id: \.self) { duration in
					Button(duration.title) { self.model.snooze(app, for: duration) }
				}
			}
		} else if app.isSnoozed && app.updateAvailable && !app.isIgnored {
			Button(SnoozeText.cancel) { self.model.cancelSnooze(for: app) }
		}
		Divider()
		Button(NSLocalizedString("OpenAction", comment: "Action to open a given app.")) { self.model.open(app) }
		Button(NSLocalizedString("RevealAction", comment: "Revea in Finder Row action")) { self.model.reveal(app) }
	}
}

/// A capsule of the action bar. The bar's buttons share the width.
private struct BarButton: View {
	let title: String
	let isProminent: Bool
	let action: () -> Void

	var body: some View {
		Button(action: self.action) {
			Text(self.title)
				.font(.system(size: 12.5, weight: .semibold))
				.lineLimit(1)
				.fixedSize()
				.foregroundStyle(Color(nsColor: self.isProminent ? Theme.Color.onAccent : Theme.Color.accentText))
				.padding(.horizontal, 12)
				.padding(.vertical, 6)
				.frame(maxWidth: .infinity)
				.background(Color(nsColor: self.isProminent ? Theme.Color.accent : Theme.Color.raisedSurface), in: .capsule)
				.contentShape(.capsule)
		}
		.buttonStyle(.plain)
	}
}
