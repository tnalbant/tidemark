//
//  OverviewView.swift
//  Latest
//

import SwiftUI

/// What the detail column shows while no app is selected: how things are, and what can be done about it.
struct ListOverview: Equatable {
	var headline = ""
	var lastCheck: String?
	var isChecking = false
	/// Updates Tidemark installs itself.
	var updatable = 0
	/// Updates the App Store installs.
	var appStore = 0
	/// Updates that open another app or a web page.
	var other = 0
	var probablyOutdated = 0
	var failed = 0
	var unchecked = 0

	enum Action {
		case updateAll, openAppStore, check
	}
}

/// Whether the introduction for new users is still to be read.
enum Welcome {

	private static let key = "WelcomeStateKey"

	/// The defaults the state is stored in. Tests replace it with a throwaway suite.
	nonisolated(unsafe) static var defaults: UserDefaults = .standard

	/// Decides once whether the user is new. Call it before the first check of the launch.
	static func prepare(hasCheckedBefore: Bool) {
		guard defaults.string(forKey: key) == nil else { return }
		defaults.set(hasCheckedBefore ? "done" : "pending", forKey: key)
	}

	static var isPending: Bool { defaults.string(forKey: key) == "pending" }

	static func finish() { defaults.set("done", forKey: key) }
}

struct OverviewView: View {
	let overview: ListOverview
	let perform: (ListOverview.Action) -> Void
	@State private var showsWelcome = Welcome.isPending

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 18) {
				if self.showsWelcome {
					WelcomeCard { self.showsWelcome = false }
				}
				VStack(alignment: .leading, spacing: 4) {
					Text(self.overview.headline)
						.font(.system(size: 26, weight: .bold))
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityAddTraits(.isHeader)
					if let lastCheck = self.overview.lastCheck, !self.overview.isChecking {
						Text(lastCheck).foregroundStyle(.secondary)
					}
				}
				if !self.rows.isEmpty {
					VStack(spacing: 0) {
						ForEach(Array(self.rows.enumerated()), id: \.element.id) { index, row in
							if index > 0 { Divider().padding(.leading, 52) }
							self.view(for: row)
						}
					}
					.card()
				}
				Text(NSLocalizedString("OverviewHint", value: "Select an app in the list to see its details and release notes.", comment: "Hint below the overview that is shown while no app is selected."))
					.font(.callout)
					.foregroundStyle(.secondary)
			}
			.padding(24)
			.frame(maxWidth: 560, alignment: .leading)
			.frame(maxWidth: .infinity)
		}
	}

	private struct Row: Identifiable {
		let id: String
		let symbol: String
		let count: Int
		let title: String
		var button: String?
		var isProminent = false
		var action: ListOverview.Action?
	}

	private var rows: [Row] {
		[
			Row(id: "updatable", symbol: "arrow.down.circle.fill", count: self.overview.updatable, title: NSLocalizedString("OverviewUpdatable", value: "Tidemark can install", comment: "Overview row: the number of updates Tidemark installs itself."), button: NSLocalizedString("MenuBarUpdateAll", value: "Update All", comment: "Menu bar action to update all apps."), isProminent: true, action: .updateAll),
			Row(id: "store", symbol: "bag", count: self.overview.appStore, title: NSLocalizedString("OverviewAppStore", value: "Updated in the App Store", comment: "Overview row: the number of updates the App Store installs."), button: NSLocalizedString("AppStoreShortTitle", value: "App Store", comment: "Short title of the button that opens an app's page in the App Store, where it is updated."), action: .openAppStore),
			Row(id: "other", symbol: "arrow.up.forward.app", count: self.overview.other, title: NSLocalizedString("OverviewOther", value: "Update themselves when you open them", comment: "Overview row: the number of updates that the apps install themselves.")),
			Row(id: "outdated", symbol: "clock.badge.questionmark", count: self.overview.probablyOutdated, title: NSLocalizedString("OverviewOutdated", value: "Probably outdated", comment: "Overview row: the number of apps that are probably outdated.")),
			Row(id: "failed", symbol: "exclamationmark.triangle", count: self.overview.failed, title: NSLocalizedString("OverviewFailed", value: "Could not be checked", comment: "Overview row: the number of apps whose check failed."), button: NSLocalizedString("RetryCheckAction", value: "Try Again", comment: "Button next to the apps that could not be checked. It checks for updates again."), action: .check),
			Row(id: "unchecked", symbol: "questionmark.circle", count: self.overview.unchecked, title: NSLocalizedString("OverviewUnchecked", value: "Not checked, because no source knows them", comment: "Overview row: the number of apps nothing knows a newest version of."))
		].filter { $0.count > 0 }
	}

	private func view(for row: Row) -> some View {
		HStack(spacing: 12) {
			Image(systemName: row.symbol)
				.font(.system(size: 17))
				.foregroundStyle(row.isProminent ? Color(nsColor: Theme.Color.accentText) : .secondary)
				.frame(width: 24)
				.accessibilityHidden(true)
			Text("\(row.count)")
				.font(.system(size: 15, weight: .semibold))
				.monospacedDigit()
				.frame(minWidth: 22, alignment: .trailing)
			Text(row.title)
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 8)
			if let button = row.button, let action = row.action {
				if row.isProminent {
					Button(button) { self.perform(action) }.buttonStyle(.glassProminent)
				} else {
					Button(button) { self.perform(action) }.buttonStyle(.glass).disabled(action == .check && self.overview.isChecking)
				}
			}
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 11)
		.accessibilityElement(children: .contain)
	}
}

/// Greets new users, says what Tidemark does and lets them choose how present it is.
private struct WelcomeCard: View {
	let dismiss: () -> Void
	@State private var showsInMenuBar = AutomationSettings.showInMenuBar
	@State private var opensAtLogin = LoginItem.isEnabled
	@State private var notifies = AutomationSettings.notifyAboutUpdates

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(NSLocalizedString("WelcomeTitle", value: "Welcome to Tidemark", comment: "Title of the introduction shown to new users."))
				.font(.system(size: 17, weight: .semibold))
			Text(NSLocalizedString("WelcomeText", value: "Tidemark looks for new versions of the apps on your Mac: at the update address of each app, in the App Store and in Homebrew's public list. It installs nothing without being asked, and keeps a copy of the old version so you can go back.", comment: "Text of the introduction shown to new users."))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			self.toggle(NSLocalizedString("ShowInMenuBar", value: "Show Tidemark in the menu bar", comment: "Settings checkbox for the menu bar item."), isOn: self.$showsInMenuBar)
			self.toggle(NSLocalizedString("OpenAtLogin", value: "Open Tidemark at login", comment: "Settings checkbox for the login item."), isOn: Binding(get: { self.opensAtLogin }, set: { self.opensAtLogin = LoginItem.set($0) }))
			self.toggle(NSLocalizedString("NotifyAboutUpdates", value: "Notify me when updates are available", comment: "Settings checkbox for update notifications."), isOn: self.$notifies)
			HStack {
				Text(NSLocalizedString("WelcomeSettingsHint", value: "You can change all of this in the settings.", comment: "Hint in the introduction shown to new users."))
					.font(.caption)
					.foregroundStyle(.secondary)
				Spacer()
				Button(NSLocalizedString("WelcomeDone", value: "Got It", comment: "Button that closes the introduction shown to new users.")) { self.finish() }
					.buttonStyle(.glassProminent)
			}
		}
		.toggleStyle(.switch)
		.padding(18)
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.onChange(of: self.showsInMenuBar) { _, value in AutomationSettings.showInMenuBar = value }
		.onChange(of: self.notifies) { _, value in AutomationSettings.notifyAboutUpdates = value }
	}

	/// A switch at the trailing edge, as in the settings.
	private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
		Toggle(isOn: isOn) {
			Text(title).frame(maxWidth: .infinity, alignment: .leading)
		}
	}

	private func finish() {
		Welcome.finish()
		// Only now, when the user knows what the question is about.
		UpdateNotifier.shared.requestAuthorizationIfNeeded()
		self.dismiss()
	}
}
