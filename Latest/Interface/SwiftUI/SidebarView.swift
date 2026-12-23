//
//  SidebarView.swift
//  Latest
//

import SwiftUI

struct SidebarView: View {
	@Bindable var model: AppListModel
	@FocusState private var focus: Field?
	@State private var didFocusList = false

	private enum Field {
		case search, list
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			self.header
			self.actionBar
			self.searchField
			if let state = self.model.emptyState {
				EmptyListView(state: state) { self.model.performEmptyStateAction() }
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				self.list
			}
		}
		.padding(.top, -6)
		.defaultFocus(self.$focus, .list)
		.tint(Color(nsColor: Theme.Color.accent))
		.onChange(of: self.model.searchFocusRequest) { self.focus = .search }
	}

	private var header: some View {
		HStack(spacing: 8) {
			VStack(alignment: .leading, spacing: 1) {
				Text(self.model.title)
					.font(.system(size: 24, weight: .bold))
					.monospacedDigit()
					.lineLimit(1)
					.minimumScaleFactor(0.65)
					.accessibilityAddTraits(.isHeader)
				Text(self.model.subtitle)
					.font(.system(size: 11.5))
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.help(self.model.statusText)
			}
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
			Button { self.model.showOverview() } label: {
				Image(systemName: "house")
					.font(.system(size: 13, weight: .semibold))
					.frame(width: 18, height: 18)
			}
			.buttonStyle(.glass)
			.buttonBorderShape(.circle)
			.disabled(self.model.selectedIDs.isEmpty)
			.help(OverviewText.title)
			.accessibilityLabel(OverviewText.title)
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
		.padding(.leading, 18)
		.padding(.trailing, 14)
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

	private var list: some View {
		ScrollViewReader { proxy in
			List(selection: self.$model.selectedIDs) {
				ForEach(self.model.sections) { section in
					Section {
						if self.model.isExpanded(section.kind) {
							ForEach(section.rows) { self.row($0) }
						}
					} header: {
						self.header(of: section)
					}
					.listSectionSeparator(.hidden)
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
			.onKeyPress(.escape) {
				guard !self.model.selectedIDs.isEmpty else { return .ignored }
				self.model.showOverview()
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
			.onChange(of: self.model.groupRequest) { _, request in
				guard let request, let row = self.model.sections.first(where: { $0.kind == request.kind })?.rows.first else { return }
				// The rows of a group that was just opened are only there after the update.
				DispatchQueue.main.async { withAnimation(.snappy) { proxy.scrollTo(row.id, anchor: .top) } }
			}
		}
	}

	@ViewBuilder private func header(of section: ListSection) -> some View {
		HStack(spacing: 8) {
			if section.kind.isCollapsible {
				self.groupToggle(section)
			} else {
				Text("\(section.title) · \(section.rows.count)")
					.font(.system(size: 11.5, weight: .semibold))
					.foregroundStyle(.secondary)
					.lineLimit(1)
				Spacer(minLength: 4)
				if section.kind == .appStore {
					self.headerLink(NSLocalizedString("OpenAppStoreLink", value: "Open App Store", comment: "Link next to the group of App Store updates. It opens the App Store's updates page."), symbol: "arrow.up.forward") { self.model.openAppStoreUpdates() }
						.help(NSLocalizedString("AppStoreUpdatesToolTip", value: "Open the updates page of the App Store, where these apps are updated", comment: "Tool tip of the button that opens the App Store's updates page."))
				}
			}
		}
		.padding(.horizontal, 10)
		.padding(.top, section.kind.isCollapsible ? 2 : 4)
		.padding(.bottom, 2)
	}

	/// Opens and closes a group. The whole line reacts, also around the link in it.
	private func groupToggle(_ section: ListSection) -> some View {
		let isExpanded = self.model.isExpanded(section.kind)
		let toggle = { withAnimation(.snappy(duration: 0.2)) { self.model.toggle(section.kind) } }
		return HStack(spacing: 8) {
			Button(action: toggle) {
				Text(section.title)
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(Color(nsColor: Theme.Color.text))
					.lineLimit(1)
					.frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
					.contentShape(.rect)
			}
			.accessibilityLabel("\(section.title), \(section.rows.count)")
			.accessibilityValue(isExpanded ? NSLocalizedString("GroupExpanded", value: "expanded", comment: "Spoken state of an open group in the app list.") : NSLocalizedString("GroupCollapsed", value: "collapsed", comment: "Spoken state of a closed group in the app list."))
			if section.isFailed && isExpanded {
				self.headerLink(NSLocalizedString("RetryCheckAction", value: "Try Again", comment: "Button next to the apps that could not be checked. It checks for updates again.")) { self.model.checkForUpdates() }
					.disabled(self.model.isChecking)
			}
			Button(action: toggle) {
				HStack(spacing: 6) {
					Text("\(section.rows.count)").font(.system(size: 12)).monospacedDigit()
					Image(systemName: "chevron.right")
						.font(.system(size: 10, weight: .bold))
						.rotationEffect(.degrees(isExpanded ? 90 : 0))
				}
				.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
				.frame(minHeight: 26)
				.contentShape(.rect)
			}
			.accessibilityHidden(true)
		}
		.buttonStyle(.plain)
		// A search opens every group by itself.
		.disabled(!self.model.query.isEmpty)
	}

	private func headerLink(_ title: String, symbol: String? = nil, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			HStack(spacing: 4) {
				Text(title)
				if let symbol { Image(systemName: symbol).font(.system(size: 9.5, weight: .bold)).accessibilityHidden(true) }
			}
			.font(.system(size: 11.5, weight: .semibold))
			.foregroundStyle(Color(nsColor: Theme.Color.accentText))
			.lineLimit(1)
			.fixedSize()
			.contentShape(.rect)
		}
		.buttonStyle(.plain)
	}

	// MARK: - Action bar

	/// The main command of the window. It is only there when there is something to do.
	@ViewBuilder private var actionBar: some View {
		if self.model.canCancelAll || self.model.canUpdateSelected || self.model.canUpdateAll {
			HStack(spacing: 8) {
				if self.model.canCancelAll {
					BarButton(title: NSLocalizedString("CancelAllUpdatesAction", value: "Cancel All", comment: "Button that cancels all running and waiting updates."), isProminent: false) { self.model.cancelAll() }
						.help(NSLocalizedString("CancelAllUpdatesHelp", value: "Stops all updates that are not being installed yet", comment: "Tool tip of the button that cancels all updates."))
				}
				if self.model.canUpdateSelected {
					BarButton(title: self.updateSelectedTitle(self.model.selectedUpdatableCount), isProminent: true) { DispatchQueue.main.async { self.model.updateSelected() } }
						.help(NSLocalizedString("UpdateSelectedToolTip", value: "Update only the selected apps", comment: "Tool tip of the button that updates only the selected apps."))
				} else if self.model.canUpdateAll {
					BarButton(title: self.updateAllTitle, isProminent: true) { DispatchQueue.main.async { self.model.updateAll() } }
						.help(NSLocalizedString("UpdateAllToolbarItemToolTip", value: "Update all Apps", comment: "Tool tip of a toolbar button that performs updates for all apps with update available"))
				}
			}
			.padding(.horizontal, 14)
		}
	}

	private func updateSelectedTitle(_ count: Int) -> String {
		String(format: NSLocalizedString("UpdateSelectedCount", value: "Update Selected (%d)", comment: "Button that updates only the selected apps. The placeholder is the number of apps that can be updated."), count)
	}

	/// The number says how many updates the button installs, which can be fewer than there are.
	private var updateAllTitle: String {
		guard self.model.updatableCount > 1 else {
			return NSLocalizedString("UpdateOneApp", value: "Update 1 App", comment: "Title of the main button when Tidemark can install one update.")
		}
		return String(format: NSLocalizedString("UpdateSomeAppsCount", value: "Update %d Apps", comment: "Title of the main button. The placeholder is the number of updates Tidemark can install, which is at least 2."), self.model.updatableCount)
	}

	private func row(_ row: AppRow) -> some View {
		let isSelected = self.model.selectedIDs.contains(row.id)
		return AppRowView(row: row, query: self.model.query)
			.tag(row.id)
			.id(row.id)
			.listRowSeparator(.hidden)
			// The row paints its own soft highlight; the text has fixed colors that stay readable on it.
			.listRowBackground(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(Color(nsColor: Theme.Color.accentSoft))
					.opacity(isSelected ? 1 : 0)
					.padding(.horizontal, 8)
					.background(SystemHighlightRemover())
			)
			.listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 8))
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
			Divider()
		}
		appCommands(for: app, model: self.model)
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
				.font(.system(size: 13, weight: .semibold))
				.lineLimit(1)
				.minimumScaleFactor(0.75)
				.foregroundStyle(Color(nsColor: self.isProminent ? Theme.Color.onAccent : Theme.Color.accentText))
				.padding(.horizontal, 12)
				.padding(.vertical, 8)
				.frame(maxWidth: .infinity)
				.background(Color(nsColor: self.isProminent ? Theme.Color.accent : Theme.Color.raisedSurface), in: .capsule)
				.contentShape(.capsule)
		}
		.buttonStyle(.plain)
	}
}

/// Turns off the table's own selection highlight, which fills the whole width in the system accent color.
///
/// SwiftUI has no way to change it. The view sits in the background of a row and finds the table around it.
private struct SystemHighlightRemover: NSViewRepresentable {
	final class Finder: NSView {
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			var view = self.superview
			while let current = view {
				if let table = current as? NSTableView {
					if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
					return
				}
				view = current.superview
			}
		}

		// Clicks belong to the row.
		override func hitTest(_ point: NSPoint) -> NSView? { nil }
	}

	func makeNSView(context: Context) -> Finder { Finder() }
	func updateNSView(_ view: Finder, context: Context) {}
}
