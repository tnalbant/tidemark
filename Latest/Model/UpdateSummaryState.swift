//
//  UpdateSummaryState.swift
//  Latest
//

import Foundation

/// The single description of "how are the updates doing", shared by every place that summarizes it
/// (sidebar headline, window subtitle, menu bar), so they can never disagree.
enum UpdateSummaryState: Equatable {

	/// A scan is running.
	case checking

	/// No full scan has completed yet.
	case neverChecked

	/// Updates are available and visible in the list.
	case updatesAvailable(count: Int)

	/// The last scan succeeded and no update exists, visible or hidden.
	case upToDate

	/// The last scan succeeded and found no update, but some apps nothing checks are probably outdated.
	case noUpdates(probablyOutdated: Int)

	/// Nothing is visible, but updates exist that the current list settings hide.
	case hiddenUpdates(count: Int)

	/// The last scan could not check some apps.
	case partial(failedApps: Int)

	/// The last scan could not check any app.
	case failed(failedApps: Int)

	/// The last scan had no apps to check.
	case nothingToCheck

	/// Derives the state.
	///
	/// "Up to date" is only reported after a successful scan, with no scan running and no update
	/// found, visible or hidden, and no app that is probably outdated.
	static func make(isChecking: Bool, lastOutcome: UpdateCheckOutcome?, visibleUpdateCount: Int, hiddenUpdateCount: Int, probablyOutdatedCount: Int = 0) -> UpdateSummaryState {
		if isChecking { return .checking }
		if visibleUpdateCount > 0 { return .updatesAvailable(count: visibleUpdateCount) }
		guard let lastOutcome else { return .neverChecked }
		if hiddenUpdateCount > 0 { return .hiddenUpdates(count: hiddenUpdateCount) }

		switch lastOutcome {
		case .success:
			return probablyOutdatedCount > 0 ? .noUpdates(probablyOutdated: probablyOutdatedCount) : .upToDate
		case .partial(let count):
			return .partial(failedApps: count)
		case .failed(let count):
			return .failed(failedApps: count)
		case .nothingToCheck:
			return .nothingToCheck
		}
	}

	/// Whether the state may be presented as "everything is up to date".
	var isUpToDate: Bool {
		self == .upToDate
	}

}

extension UpdateSummaryState {

	/// A short localized description, used for the window subtitle and as the base of other summaries.
	var text: String {
		switch self {
		case .checking:
			return NSLocalizedString("CheckingForUpdatesStatus", value: "Checking for updates…", comment: "Status shown while installed apps are checked for updates.")
		case .neverChecked:
			return NSLocalizedString("NoUpdateChecksYet", value: "No update check has run yet", comment: "Status before the first update check.")
		case .updatesAvailable(let count):
			let format = NSLocalizedString("NumberOfUpdatesAvailable", value: "%d updates available", comment: "number of updates available")
			return String.localizedStringWithFormat(format, count)
		case .upToDate:
			return NSLocalizedString("EverythingCurrentHeadline", value: "Everything is up to date", comment: "Large sidebar headline when no updates are available.")
		case .noUpdates(let count):
			return NSLocalizedString("NoUpdatesFoundStatus", value: "No updates found", comment: "Status when no updates were found, but some apps are probably outdated.") + " · " + Self.outdatedText(count)
		case .hiddenUpdates(let count):
			let format = NSLocalizedString("HiddenUpdatesHeadline", value: "%d updates hidden by filters", comment: "Summary when updates exist that the current list settings hide. The placeholder is the number of updates.")
			return String.localizedStringWithFormat(format, count)
		case .partial(let failedApps):
			let format = NSLocalizedString("ScanPartialStatus", value: "%d apps could not be checked", comment: "Status for a partial update check. The placeholder is the number of failed apps.")
			return String.localizedStringWithFormat(format, failedApps)
		case .failed:
			return NSLocalizedString("ScanFailedStatus", value: "Update check failed", comment: "Status when no app could be checked successfully.")
		case .nothingToCheck:
			return NSLocalizedString("NothingToCheckHeadline", value: "No apps to check", comment: "Summary when the last update check had no apps to check.")
		}
	}

	/// How many apps are probably outdated.
	static func outdatedText(_ count: Int) -> String {
		String.localizedStringWithFormat(NSLocalizedString("ProbablyOutdatedStatus", value: "%d probably outdated", comment: "Added to the status. The placeholder is the number of apps that are probably outdated, although Tidemark cannot check them."), count)
	}

	/// How many apps are probably outdated, when the state itself does not say it.
	func outdatedNote(for count: Int) -> String? {
		guard count > 0 else { return nil }
		switch self {
		case .updatesAvailable, .hiddenUpdates, .partial: return Self.outdatedText(count)
		case .checking, .neverChecked, .upToDate, .noUpdates, .failed, .nothingToCheck: return nil
		}
	}

	/// How many apps the last check could not check, when the state itself is about something else.
	///
	/// Found updates must not hide that the picture is incomplete.
	func failureNote(for outcome: UpdateCheckOutcome?) -> String? {
		guard let outcome, outcome.failedAppCount > 0 else { return nil }
		switch self {
		case .updatesAvailable, .hiddenUpdates:
			return UpdateSummaryState.partial(failedApps: outcome.failedAppCount).text
		case .checking, .neverChecked, .upToDate, .noUpdates, .partial, .failed, .nothingToCheck:
			return nil
		}
	}

}

extension UpdateCheckCoordinator {

	/// The current summary state, derived from the live scan state and the data store.
	var summaryState: UpdateSummaryState {
		let provider = self.appProvider
		let visible = provider.visibleUpdateCount
		return UpdateSummaryState.make(
			isChecking: self.isChecking,
			lastOutcome: self.lastOutcome,
			visibleUpdateCount: visible,
			hiddenUpdateCount: provider.hiddenUpdateCount,
			probablyOutdatedCount: self.probablyOutdatedCount
		)
	}

}
