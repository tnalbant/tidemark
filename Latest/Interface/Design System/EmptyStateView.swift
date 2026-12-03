//
//  EmptyStateView.swift
//  Latest
//

import Foundation

/// The states the empty screen can show.
enum EmptyState: Equatable {

	/// All apps are up to date.
	case upToDate(lastCheck: Date?)

	/// A search did not return any results. The associated value is the search text.
	case noSearchResults(query: String)

	/// The selected list filter has no apps, although other filters do.
	case emptyFilter

	/// The installed apps are currently being checked.
	case checking

	/// Updates exist, but the current settings hide them.
	case hiddenUpdates(count: Int, reason: HiddenUpdatesReason)

	/// Some apps could not be checked.
	case scanPartial(failedApps: Int)

	/// No app could be checked successfully.
	case scanFailed(failedApps: Int)

	/// No scan has completed yet. This is not evidence that apps are current.
	case neverChecked

	/// The last scan found no apps it could check.
	case nothingToCheck
}

/// Which list settings hide the updates that exist.
struct HiddenUpdatesReason: Equatable {

	/// At least one hidden update comes from an app with limited support.
	var limitedSupport: Bool

	/// At least one hidden update comes from an unsupported app.
	var unsupported: Bool

	/// Whether limited support is the only reason, which has a dedicated explanation.
	var isLimitedSupportOnly: Bool {
		self.limitedSupport && !self.unsupported
	}
}

extension EmptyState {

	/// Picks the explanation that matches why the list is really empty.
	///
	/// The order matters: what the user typed and the filter they chose explain an empty list
	/// before any global setting or scan state does, and "up to date" is only claimed after a
	/// scan that actually succeeded.
	///
	/// - Parameters:
	///   - query: The current search text, if any.
	///   - filter: The selected list filter.
	///   - hasAppsInOtherFilters: Whether the unfiltered list would show apps.
	///   - isChecking: Whether a scan is running.
	///   - hiddenUpdates: The count and reason for updates hidden by settings, if any.
	///   - lastOutcome: The outcome of the last scan.
	///   - lastCheck: When the last scan finished.
	static func resolve(query: String?, filter: AppListSnapshot.ListFilter, hasAppsInOtherFilters: Bool, isChecking: Bool, hiddenUpdates: (count: Int, reason: HiddenUpdatesReason)?, lastOutcome: UpdateCheckOutcome?, lastCheck: Date?) -> EmptyState {
		if let query, !query.isEmpty {
			return .noSearchResults(query: query)
		}

		if isChecking {
			return .checking
		}

		// An empty "Installed" scope next to a populated list is not a scan problem. The
		// "Updates" scope is explained below, because "no updates" depends on the scan result.
		if filter == .installed, hasAppsInOtherFilters {
			return .emptyFilter
		}

		if let hiddenUpdates, hiddenUpdates.count > 0 {
			return .hiddenUpdates(count: hiddenUpdates.count, reason: hiddenUpdates.reason)
		}

		switch lastOutcome {
		case .failed(let count)?:
			return .scanFailed(failedApps: count)
		case .partial(let count)?:
			return .scanPartial(failedApps: count)
		case .none:
			return .neverChecked
		case .nothingToCheck?:
			return .nothingToCheck
		case .success?:
			return .upToDate(lastCheck: lastCheck)
		}
	}

}
