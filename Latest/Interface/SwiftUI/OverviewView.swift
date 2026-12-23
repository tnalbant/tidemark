//
//  OverviewView.swift
//  Latest
//

import SwiftUI

/// What the detail column shows while no app is selected: the groups of the list that are easily overlooked.
///
/// The updates are not part of it. The list next to it already counts them and has their button.
struct ListOverview: Equatable {
	struct Group: Equatable, Identifiable {
		let kind: AppListSnapshot.Section.Kind
		let count: Int

		var id: String { self.kind.rawValue }
	}

	/// The groups worth a look, in their order.
	static let kinds: [AppListSnapshot.Section.Kind] = [.outdated, .failed, .unchecked]

	var groups: [Group] = []

	/// Counts the apps as the list groups them, so that both name the same numbers.
	init(apps: [App] = []) {
		let kinds = apps.filter { $0.isVisible() }.map(AppListSnapshot.Section.Kind.init(of:))
		self.groups = Self.kinds.compactMap { kind in
			let count = kinds.count { $0 == kind }
			return count > 0 ? Group(kind: kind, count: count) : nil
		}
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
	let log: UpdateLogModel
	/// Shows a group in the list.
	let show: (AppListSnapshot.Section.Kind) -> Void
	@State private var showsWelcome = Welcome.isPending
	@State private var showsHistory = false
	@State private var undoing: UpdateLogEntry?

	/// How many of the last updates are listed. The history has all of them.
	private static let recentCount = 5

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 26) {
				if self.showsWelcome {
					WelcomeCard { self.showsWelcome = false }
				}
				VStack(alignment: .leading, spacing: 5) {
					Text(OverviewText.title)
						.font(.system(size: 24, weight: .bold))
						.accessibilityAddTraits(.isHeader)
					Text(NSLocalizedString("OverviewBackupNote", value: "Before Tidemark installs an update, it keeps a copy of the old version for 30 days if there is room for it. You can go back to it.", comment: "Text below the title of the overview. It says that updates can be undone."))
						.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
						.fixedSize(horizontal: false, vertical: true)
				}
				if !self.overview.groups.isEmpty {
					self.section(NSLocalizedString("OverviewLookHeading", value: "Worth a Look", comment: "Heading in the overview above the groups of apps that are easily overlooked, such as probably outdated ones.")) {
						ForEach(self.overview.groups) { group in
							if group.id != self.overview.groups.first?.id { Divider().padding(.leading, 62) }
							self.row(for: group)
						}
					}
				}
				if !self.log.entries.isEmpty {
					self.section(NSLocalizedString("OverviewRecentHeading", value: "Recently Installed", comment: "Heading in the overview above the last updates Tidemark installed.")) {
						ForEach(self.log.recentInstalls(limit: Self.recentCount)) { entry in
							self.row(for: entry)
							Divider().padding(.leading, 62)
						}
						self.historyRow
					}
				}
				if self.overview.groups.isEmpty && self.log.entries.isEmpty {
					Text(NSLocalizedString("OverviewHint", value: "Select an app in the list to see its details and release notes.", comment: "Hint below the overview that is shown while no app is selected."))
						.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
				}
			}
			.padding(.horizontal, 24)
			// In line with the title of the list.
			.padding(.top, -5)
			.padding(.bottom, 24)
			.frame(maxWidth: 640, alignment: .leading)
			.frame(maxWidth: .infinity)
		}
		.sheet(isPresented: self.$showsHistory) { UpdateLogView(model: self.log) }
		.modifier(UndoUpdateAlerts(model: self.log, entry: self.$undoing))
	}

	private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			Text(title)
				.font(.system(size: 15, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			VStack(spacing: 0, content: content)
				.clipShape(.rect(cornerRadius: Theme.Radius.card))
				.card()
		}
	}

	private func row(for group: ListOverview.Group) -> some View {
		Button { self.show(group.kind) } label: {
			HStack(spacing: 14) {
				Text("\(group.count)")
					.font(.system(size: 17, weight: .semibold))
					.monospacedDigit()
					.frame(width: 34)
				VStack(alignment: .leading, spacing: 2) {
					Text(group.kind.title).fontWeight(.semibold)
					Text(OverviewText.explanation(of: group.kind))
						.font(.system(size: 12))
						.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
						.multilineTextAlignment(.leading)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 8)
				self.chevron
			}
		}
		.buttonStyle(CardRowStyle())
		.accessibilityHint(NSLocalizedString("OverviewGroupHint", value: "Shows these apps in the list", comment: "Accessibility hint of the lines in the overview that open a group of apps in the list."))
	}

	private func row(for entry: UpdateLogEntry) -> some View {
		HStack(spacing: 14) {
			HStack(spacing: 14) {
				FileIconView(path: entry.appPath, size: 34)
				VStack(alignment: .leading, spacing: 2) {
					Text(entry.appName).fontWeight(.semibold).lineLimit(1)
					Text(self.details(of: entry))
						.font(.system(size: 12))
						.monospacedDigit()
						.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 8)
			}
			.accessibilityElement(children: .combine)
			UndoUpdateButton(model: self.log, entry: entry) { self.undoing = entry }
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 10)
	}

	private func details(of entry: UpdateLogEntry) -> String {
		var parts = [entry.compactVersions, entry.date.formatted(.relative(presentation: .named))]
		if entry.isAutomatic == true { parts.append(UpdateLogText.automatic) }
		return parts.joined(separator: " · ")
	}

	private var historyRow: some View {
		Button { self.showsHistory = true } label: {
			HStack(spacing: 14) {
				Image(systemName: "list.bullet")
					.font(.system(size: 14, weight: .medium))
					.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
					.frame(width: 34)
					.accessibilityHidden(true)
				Text(NSLocalizedString("UpdateHistoryButton", value: "Update History", comment: "Tool tip and accessibility label of the button that opens the update history."))
					.fontWeight(.semibold)
				Spacer(minLength: 8)
				self.chevron
			}
			.frame(minHeight: 24)
		}
		.buttonStyle(CardRowStyle())
	}

	private var chevron: some View {
		Image(systemName: "chevron.right")
			.font(.system(size: 11, weight: .bold))
			.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
			.accessibilityHidden(true)
	}
}

/// The texts of the overview that other views and the tests use too.
enum OverviewText {
	static var title: String { NSLocalizedString("OverviewTitle", value: "Overview", comment: "Title of the page shown while no app is selected, and tool tip of the button that leads to it.") }

	/// Says in a sentence what the apps of a group have in common.
	static func explanation(of kind: AppListSnapshot.Section.Kind) -> String {
		switch kind {
		case .outdated: NSLocalizedString("OverviewOutdatedText", value: "Tidemark cannot check these apps itself, but the Homebrew catalog has newer versions.", comment: "Explains the group of probably outdated apps in the overview.")
		case .failed: NSLocalizedString("OverviewFailedText", value: "The last check of these apps failed. Select one to see why.", comment: "Explains the group of apps that could not be checked in the overview.")
		case .unchecked: NSLocalizedString("OverviewUncheckedText", value: "No source knows a newest version of these apps. If you know an app's GitHub page, you can add it.", comment: "Explains the group of apps nothing can check in the overview.")
		case .install, .appStore, .inApp, .web, .snoozed, .installed, .ignored: ""
		}
	}
}

/// A line of a card that leads somewhere. The whole line reacts, and says so under the pointer.
private struct CardRowStyle: ButtonStyle {
	private struct Line: View {
		let configuration: Configuration
		@State private var isHovered = false

		var body: some View {
			self.configuration.label
				.padding(.horizontal, 14)
				.padding(.vertical, 10)
				.background(Color.primary.opacity(self.configuration.isPressed ? 0.1 : self.isHovered ? 0.05 : 0))
				.contentShape(.rect)
				.onHover { self.isHovered = $0 }
		}
	}

	func makeBody(configuration: Configuration) -> some View { Line(configuration: configuration) }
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
