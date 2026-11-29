//
//  UpdateCheckOutcome.swift
//  Latest
//

import Foundation

/// The result of a full update check.
enum UpdateCheckOutcome: Equatable {

	case success
	/// The check ran, but there was nothing it could check. This is not evidence that apps are current.
	case nothingToCheck
	case partial(failedApps: Int)
	case failed(failedApps: Int)

	var failedAppCount: Int {
		switch self {
		case .success, .nothingToCheck:
			return 0
		case .partial(let count), .failed(let count):
			return count
		}
	}

	var allowsUpToDateState: Bool {
		self == .success
	}

	var isPartial: Bool {
		if case .partial = self { return true }
		return false
	}

	var isFailed: Bool {
		if case .failed = self { return true }
		return false
	}

	/// Builds an outcome from the number of completed checks and real failures.
	static func make(completedChecks: Int, failedApps: Int) -> UpdateCheckOutcome {
		let failures = max(0, failedApps)
		guard completedChecks > 0 || failures > 0 else { return .nothingToCheck }
		guard failures > 0 else { return .success }
		return failures >= completedChecks ? .failed(failedApps: failures) : .partial(failedApps: failures)
	}
}
