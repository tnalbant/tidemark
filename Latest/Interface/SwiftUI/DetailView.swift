//
//  DetailView.swift
//  Latest
//

import SwiftUI

/// The short statement about an app's version.
enum VersionStatus {
	static func note(for app: App) -> String {
		if app.updateAvailable {
			return NSLocalizedString("NewVersionReady", value: "New version ready", comment: "Note in the version card when an update is available.")
		}
		if app.remoteVersion != nil {
			return NSLocalizedString("VersionCurrent", value: "Up to date", comment: "Note in the version card when the installed app is current.")
		}
		if let error = app.error, !UpdateCheckCoordinator.isExpectedNonResult(error) {
			return NSLocalizedString("VersionCheckFailed", value: "Could not check", comment: "Note in the version card when the update check for the app failed.")
		}
		return NSLocalizedString("VersionNotChecked", value: "Not checked", comment: "Note in the version card for apps Latest cannot check, e.g. Mac App Store apps.")
	}
}

struct DetailView: View {
	let model: DetailModel
	@State private var showsSupportInfo = false

	var body: some View {
		Group {
			if let app = self.model.app {
				ScrollView {
					VStack(alignment: .leading, spacing: 20) {
						self.header(app)
						self.information(app)
						self.notes(for: app)
						self.releaseNotes
					}
					.padding(24)
					.frame(maxWidth: 760, alignment: .leading)
					.frame(maxWidth: .infinity)
				}
				.id(app.identifier)
			} else if let multiple = self.model.multipleSelection {
				self.multipleSelection(multiple)
			} else {
				ContentUnavailableView(
					NSLocalizedString("NoAppSelectedTitle", comment: "Title of release notes empty state"),
					systemImage: "square.stack",
					description: Text(NSLocalizedString("NoAppSelectedDescription", comment: "Description of release notes empty state"))
				)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Color(nsColor: Theme.Color.windowBackground))
		.tint(Color(nsColor: Theme.Color.accent))
	}

	// MARK: - Multiple selection

	private func multipleSelection(_ multiple: DetailModel.MultipleSelection) -> some View {
		VStack(spacing: 14) {
			Image(systemName: "square.stack.3d.up")
				.font(.system(size: 44))
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			Text(String(format: NSLocalizedString("MultipleAppsSelected", value: "%d apps selected", comment: "Title of the detail column when several apps are selected. The placeholder is the number of apps."), multiple.count))
				.font(.title2.weight(.semibold))
			if multiple.updatableCount > 0 {
				Button { self.model.onUpdateSelected?() } label: {
					Text(String(format: NSLocalizedString("UpdateSelectedCount", value: "Update Selected (%d)", comment: "Button that updates only the selected apps. The placeholder is the number of apps that can be updated."), multiple.updatableCount))
						.font(.system(size: 14, weight: .bold))
						.foregroundStyle(Color(nsColor: Theme.Color.onAccent))
						.padding(.horizontal, 26)
						.padding(.vertical, 8)
						.background(Color(nsColor: Theme.Color.accent), in: .capsule)
						.contentShape(.capsule)
				}
				.buttonStyle(.plain)
				.help(NSLocalizedString("UpdateSelectedToolTip", value: "Update only the selected apps", comment: "Tool tip of the button that updates only the selected apps."))
			}
			if multiple.count > multiple.updatableCount {
				Text(String(format: NSLocalizedString("SelectedNotUpdatableNote", value: "%d of them have no update Tidemark can install.", comment: "Note under the selection summary. The placeholder is the number of selected apps without an update Tidemark can install."), multiple.count - multiple.updatableCount))
					.font(.callout)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
			}
		}
		.padding(24)
	}

	// MARK: - Header

	private func header(_ app: App) -> some View {
		HStack(alignment: .center, spacing: 16) {
			AppIconView(app: app, size: 80)
			VStack(alignment: .leading, spacing: 6) {
				Text(app.name)
					.font(.system(size: 28, weight: .bold))
					.lineLimit(2)
					.truncationMode(.middle)
					.textSelection(.enabled)
					.help(app.name)
					.accessibilityAddTraits(.isHeader)
				if app.source != .vendor, let name = app.source.badgeName {
					Text(name)
						.font(.system(size: 11, weight: .medium))
						.foregroundStyle(.secondary)
						.padding(.horizontal, 9)
						.padding(.vertical, 3)
						.background(.quaternary.opacity(0.6), in: .capsule)
						.fixedSize()
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			VStack(alignment: .trailing, spacing: 5) {
				ActionButton(app: app, prominent: true)
					.id(app.identifier)
				if app.updateAvailable, let updater = app.externalUpdaterName {
					Text(String(format: NSLocalizedString("ExternalUpdateActionWithAppName", comment: "An explanatory text indicating where the update will be performed. The placeholder will be filled with the name of the external updater (App Store, App Name). The text will appear below the Update button, so that it reads: \"Update in XY\""), updater))
						.font(.system(size: 11))
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.trailing)
						.frame(maxWidth: 170, alignment: .trailing)
				}
			}
		}
	}

	// MARK: - Information

	private func information(_ app: App) -> some View {
		let settings = AppListSettings.shared
		return VStack(spacing: 0) {
			if let version = app.localizedVersionInformation?.compact(updateAvailable: app.updateAvailable) {
				self.informationRow(NSLocalizedString("DetailVersionLabel", value: "Version", comment: "Label of the version row.")) {
					Text(version).monospacedDigit().textSelection(.enabled)
				}
				Divider().padding(.leading, 16)
			}
			self.informationRow(NSLocalizedString("DetailStatusLabel", value: "Status", comment: "Label of the update status row.")) {
				Text(VersionStatus.note(for: app))
					.foregroundStyle(app.updateAvailable ? Color(nsColor: Theme.Color.accentText) : .secondary)
					.help(app.error?.localizedDescription ?? "")
			}
			if let date = app.latestUpdateDate {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("ReleaseDateTooltip", value: "Release date", comment: "Tooltip for a date supplied by the update source.")) {
					Text(date.formatted(date: .long, time: .omitted))
				}
			}
			if let entry = self.model.lastUpdate {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailLastUpdateLabel", value: "Last update", comment: "Label of the row showing the last update Tidemark installed for the app.")) {
					Text("\(entry.compactVersions) · \(entry.method.title) · \(entry.date.formatted(date: .abbreviated, time: .omitted))")
						.monospacedDigit()
						.textSelection(.enabled)
				}
			}
			if app.architecture != .unknown {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailArchitectureLabel", value: "Architecture", comment: "Label of the row showing which processors the app supports.")) {
					self.architectureValue(app.architecture)
				}
			}
			if settings.includeUnsupportedApps || settings.includeAppsWithLimitedSupport {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailSupportLabel", value: "Support", comment: "Label of the support status row.")) {
					Button { self.showsSupportInfo = true } label: {
						HStack(spacing: 5) {
							Image(nsImage: app.source.supportState.statusImage).accessibilityHidden(true)
							Text(app.source.supportState.compactLabel)
							Image(systemName: "info.circle")
						}
						.foregroundStyle(.secondary)
						.contentShape(.rect)
					}
					.buttonStyle(.plain)
					.popover(isPresented: self.$showsSupportInfo, arrowEdge: .bottom) {
						SupportInfoView(state: app.source.supportState)
					}
				}
			}
		}
		.card()
	}

	@ViewBuilder private func architectureValue(_ architecture: ArchitectureSupport) -> some View {
		switch architecture {
		case .appleSilicon:
			Text(NSLocalizedString("ArchitectureAppleSilicon", value: "Apple Silicon", comment: "Architecture value for apps built for Apple silicon."))
		case .universal:
			Text(NSLocalizedString("ArchitectureUniversal", value: "Universal (Apple Silicon + Intel)", comment: "Architecture value for apps built for both Apple silicon and Intel."))
		case .intelOnly:
			HStack(spacing: 5) {
				Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Theme.Color.warningText)).accessibilityHidden(true)
				Text(NSLocalizedString("ArchitectureIntelOnly", value: "Intel only", comment: "Architecture value for apps built only for Intel Macs."))
			}
		case .unknown:
			EmptyView()
		}
	}

	/// Warning notes about the app, shown below the information card.
	@ViewBuilder private func notes(for app: App) -> some View {
		if app.isIntelOnly {
			self.noteCard(NSLocalizedString("IntelOnlyWarning", value: "This app is built only for Intel Macs and runs through Rosetta on Apple silicon. Apple has said Rosetta will stay available for all apps only through macOS 27; after that it remains just for some older games. Look for an Apple silicon version or an alternative.", comment: "Warning shown in the detail pane for apps built only for Intel Macs."))
		}
		if let years = app.mayBeAbandonedYears {
			self.noteCard(String(format: NSLocalizedString("MayBeAbandonedNote", value: "No new version in over %d years — the developer may have stopped working on this app.", comment: "Note shown when the newest known release is old. The placeholder is the number of years."), years))
		}
	}

	private func noteCard(_ text: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 8) {
			Image(systemName: "exclamationmark.triangle.fill")
				.foregroundStyle(Color(nsColor: Theme.Color.warningText))
				.accessibilityHidden(true)
			Text(text)
				.font(.system(size: 12))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 0)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 11)
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
	}

	private func informationRow(_ title: String, @ViewBuilder value: () -> some View) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 12) {
			Text(title)
			Spacer(minLength: 8)
			value()
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.trailing)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 11)
	}

	// MARK: - Release Notes

	@ViewBuilder private var releaseNotes: some View {
		switch self.model.notes {
		case .none:
			EmptyView()
		case .loading:
			ProgressView(Bundle.main.localizedString(forKey: "iLi-Yb-UfX.title", value: "Loading Release Notes", table: "Main"))
				.controlSize(.small)
				.frame(maxWidth: .infinity)
				.padding(.vertical, 32)
		case .notes(let text, let isGeneric):
			VStack(alignment: .leading, spacing: 10) {
				HStack {
					Text(NSLocalizedString("WhatsNewTitle", value: "What’s New", comment: "Title above the release notes."))
						.font(.system(size: 19, weight: .bold))
						.accessibilityAddTraits(.isHeader)
					Spacer()
					if isGeneric {
						Text(NSLocalizedString("GeneralChangelogBadge", value: "General changelog", comment: "Badge shown when release notes come from a general changelog."))
							.font(.system(size: 11, weight: .medium))
							.foregroundStyle(Color(nsColor: Theme.Color.accentText))
							.padding(.horizontal, 9)
							.padding(.vertical, 3)
							.background(Color(nsColor: Theme.Color.accentSoft), in: .capsule)
					}
				}
				.padding(.horizontal, 4)
				ReleaseNotesTextView(text: text)
					.padding(16)
					.clipped()
					.card()
			}
		case .failed(let error, let url):
			VStack(spacing: 8) {
				let localized = error as? LocalizedError
				Text(localized?.failureReason != nil ? error.localizedDescription : Bundle.main.localizedString(forKey: "Cm3-IX-Kw4.title", value: "Failed to load the release notes!", table: "Main"))
					.font(.system(size: 15, weight: .semibold))
				Text(localized?.failureReason ?? error.localizedDescription)
					.foregroundStyle(.secondary)
				if let url {
					HStack {
						Button(NSLocalizedString("RetryScanAction", value: "Try Again", comment: "Button that retries a failed or partial update check.")) { self.model.retry() }
						Button(NSLocalizedString("OpenInBrowserAction", value: "Open in Browser", comment: "Button that opens the release notes page in the default browser.")) { NSWorkspace.shared.open(url) }
					}
					.buttonStyle(.glass)
					.padding(.top, 6)
				}
			}
			.multilineTextAlignment(.center)
			.padding(24)
			.frame(maxWidth: .infinity)
			.card()
		}
	}
}

extension View {
	/// The grouped card surface.
	func card() -> some View {
		self.background(Color(nsColor: Theme.Color.surface), in: .rect(cornerRadius: Theme.Radius.card))
	}
}

/// Explains what a support state means.
struct SupportInfoView: View {
	let state: App.Source.SupportState

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 6) {
				Image(nsImage: self.state.statusImage).accessibilityHidden(true)
				Text(self.state.label).font(.headline)
			}
			Text(self.explanation)
				.fixedSize(horizontal: false, vertical: true)
			if case .full = self.state {
				Button(Bundle.main.localizedString(forKey: "pNJ-Hl-Qxz.title", value: "Report Issue…", table: "Main")) {
					NSWorkspace.shared.open(URL(string: "https://github.com/tnalbant/tidemark/issues")!)
				}
			}
		}
		.padding(16)
		.frame(width: 300, alignment: .leading)
	}

	private var explanation: String {
		switch self.state {
		case .none: NSLocalizedString("NoSupportDescription", comment: "Description for apps without support.")
		case .limited: NSLocalizedString("LimitedSupportDescription", comment: "Description for apps with limited support.")
		case .full: NSLocalizedString("FullSupportDescription", comment: "Description for apps with full support.")
		}
	}
}
