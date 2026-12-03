//
//  EmptyListView.swift
//  Latest
//

import SwiftUI

/// Explains why the list is empty and offers the matching way out.
struct EmptyListView: View {
	let state: EmptyState
	let action: () -> Void

	var body: some View {
		let content = Content(self.state)
		VStack(spacing: 10) {
			Image(systemName: content.symbol)
				.font(.system(size: 40, weight: .light))
				.foregroundStyle(content.color)
				.accessibilityHidden(true)
			Text(content.title)
				.font(.system(size: 15, weight: .semibold))
			Text(content.message)
				.foregroundStyle(.secondary)
			if let button = content.button {
				Button(button, action: self.action)
					.buttonStyle(.glass)
					.controlSize(.large)
			}
		}
		.multilineTextAlignment(.center)
		.padding(24)
	}

	private struct Content {
		var symbol: String
		var color: Color = .secondary
		var title: String
		var message: String
		var button: String?

		init(_ state: EmptyState) {
			let checkAgain = NSLocalizedString("CheckAgainAction", value: "Check Again", comment: "Button on the empty updates screen that checks for updates again.")
			let noUpdates = NSLocalizedString("NoUpdatesDescription", value: "Check your installed apps for available updates.", comment: "Description on the empty updates screen before the first check.")
			switch state {
			case .upToDate(let lastCheck):
				symbol = "checkmark.circle"
				color = Color(nsColor: Theme.Color.accent)
				title = NSLocalizedString("EverythingUpToDateTitle", value: "Everything is up to date", comment: "Empty state title when no updates are available.")
				message = lastCheck.map { ScanStatusFormatter.lastCheckedText(for: $0) } ?? noUpdates
				button = checkAgain
			case .noSearchResults(let query):
				symbol = "magnifyingglass"
				title = NSLocalizedString("NoSearchResultsTitle", value: "No matching apps", comment: "Empty state title when an app search has no results.")
				message = String.localizedStringWithFormat(NSLocalizedString("NoSearchResultsQueryDescription", value: "No app matches “%@”. Try a different name or search term.", comment: "Empty state description when an app search has no results. The placeholder is the text that was searched for."), query)
				button = NSLocalizedString("ClearSearchAction", value: "Clear Search", comment: "Button on the empty search screen that clears the search text.")
			case .emptyFilter:
				symbol = "line.3.horizontal.decrease.circle"
				title = NSLocalizedString("EmptyFilterTitle", value: "No apps in this filter", comment: "Empty state title when the selected list filter has no apps.")
				message = NSLocalizedString("EmptyFilterDescription", value: "Other filters still list apps. Show all apps to see them.", comment: "Empty state description when the selected list filter has no apps but the full list does.")
				button = NSLocalizedString("ShowAllAction", value: "Show All", comment: "Button on the empty filter screen that switches back to the full list.")
			case .checking:
				symbol = "arrow.triangle.2.circlepath"
				title = NSLocalizedString("CheckingForUpdatesStatus", value: "Checking for updates…", comment: "Status shown while installed apps are checked for updates.")
				message = NSLocalizedString("CheckingForUpdatesDescription", value: "Installed apps are being checked. This may take a moment.", comment: "Description shown during the first update check.")
			case .hiddenUpdates(let count, let reason):
				symbol = "eye.slash"
				title = NSLocalizedString("HiddenUpdatesTitle", value: "Updates are hidden", comment: "Empty state title when updates exist but are filtered out by the current settings.")
				if reason.isLimitedSupportOnly {
					message = count == 1
						? NSLocalizedString("HiddenUpdatesDescriptionOne", value: "One app has an update, but limited-support apps are hidden.", comment: "Empty state description when one update is hidden by the limited-support setting.")
						: String.localizedStringWithFormat(NSLocalizedString("HiddenUpdatesDescriptionMany", value: "%d apps have updates, but limited-support apps are hidden.", comment: "Empty state description when multiple updates are hidden by the limited-support setting. The placeholder is the number of apps."), count)
					button = NSLocalizedString("ShowLimitedSupportAction", value: "Show Limited Support", comment: "Button on the empty updates screen that reveals apps with limited support.")
				} else {
					message = count == 1
						? NSLocalizedString("HiddenUpdatesGenericDescriptionOne", value: "One app has an update, but your app list settings hide it.", comment: "Empty state description when one update is hidden by the support settings.")
						: String.localizedStringWithFormat(NSLocalizedString("HiddenUpdatesGenericDescriptionMany", value: "%d apps have updates, but your app list settings hide them.", comment: "Empty state description when multiple updates are hidden by the support settings. The placeholder is the number of apps."), count)
					button = NSLocalizedString("ShowHiddenUpdatesAction", value: "Show Hidden Updates", comment: "Button on the empty updates screen that reveals hidden apps with updates.")
				}
			case .scanPartial(let count):
				symbol = "exclamationmark.triangle"
				color = .orange
				title = NSLocalizedString("ScanPartialTitle", value: "Some apps could not be checked", comment: "Title shown when an update check could not inspect every app.")
				message = String.localizedStringWithFormat(NSLocalizedString("ScanPartialDescription", value: "%d apps could not be checked. Available update information is shown, but the list may be incomplete.", comment: "Description shown when an update check could not inspect every app. The placeholder is the number of failed apps."), count)
				button = NSLocalizedString("RetryScanAction", value: "Try Again", comment: "Button that retries a failed or partial update check.")
			case .scanFailed(let count):
				symbol = "exclamationmark.triangle"
				color = .orange
				title = NSLocalizedString("ScanFailedTitle", value: "Update check failed", comment: "Title shown when an update check could not inspect every app.")
				message = String.localizedStringWithFormat(NSLocalizedString("ScanFailedDescription", value: "%d apps could not be checked. Latest cannot confirm that everything is up to date.", comment: "Description shown when an update check could not inspect every app. The placeholder is the number of failed apps."), count)
				button = NSLocalizedString("RetryScanAction", value: "Try Again", comment: "Button that retries a failed or partial update check.")
			case .neverChecked:
				symbol = "clock"
				title = NSLocalizedString("NoUpdateChecksYet", value: "No update check has run yet", comment: "Status before the first update check.")
				message = noUpdates
				button = checkAgain
			case .nothingToCheck:
				symbol = "questionmark.folder"
				title = NSLocalizedString("NothingToCheckHeadline", value: "No apps to check", comment: "Summary when the last update check had no apps to check.")
				message = NSLocalizedString("NothingToCheckDescription", value: "Tidemark found no apps it can check in the watched folders.", comment: "Empty state description when the last update check had no apps to check.")
				button = checkAgain
			}
		}
	}
}
