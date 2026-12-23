//
//  LatestError.swift
//  Latest
//
//  Created by Max Langer on 08.01.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

import Foundation

/// Provides errors within the app's error domain.
enum LatestError: LocalizedError, Equatable {
	
	/// The update info for a given app could not be loaded.
	case updateInfoUnavailable
	
	/// The app is not managed by Homebrew, so no update check applies.
	case notManagedByHomebrew

	/// Nothing checks the app, but the Homebrew catalog lists it. Carries what the catalog says.
	case onlyInCatalog(CatalogHint)

	/// The app and the Homebrew cask number their releases differently (e.g. a release year versus a
	/// version), so they cannot be compared and no update is reported.
	case versionSchemeMismatch

	/// An error to be used when no release notes were found for a given app.
	case releaseNotesUnavailable

	/// GitHub refused further requests for now. The date is when requests are allowed again, if known.
	case githubRateLimited(resetDate: Date?)

	/// The repository has no published stable release, or it does not exist.
	case githubNoRelease(repository: String)

	/// GitHub could not be reached and nothing was stored from an earlier check.
	case githubUnreachable

	/// The latest release's tag cannot be compared with the installed version.
	case githubVersionUnusable(tag: String)

	case custom(title: String, description: String?)
	
	
	// MARK: - Localized Error Protocol
	
	/// The localized description of the error.
	var localizedDescription: String {
		switch self {
			case .updateInfoUnavailable:
				return NSLocalizedString("UpdateInfoUnavailableError", comment: "Short description of error stating that update info could not be retrieved for a given app.")

			case .notManagedByHomebrew, .onlyInCatalog:
				return NSLocalizedString("NotManagedByHomebrewError", value: "Not managed by Homebrew", comment: "Internal result for apps that have no Homebrew cask.")
				
			case .versionSchemeMismatch:
				return NSLocalizedString("VersionSchemeMismatchError", value: "Version numbers cannot be compared with Homebrew", comment: "Shown for apps whose Homebrew cask numbers releases differently than the app itself, so no update is reported.")

			case .releaseNotesUnavailable:
				return NSLocalizedString("ReleaseNotesUnavailableError", comment: "Short description of error that no release notes were found.")
			
			case .githubRateLimited:
				return NSLocalizedString("GitHubRateLimitedError", value: "GitHub limit reached", comment: "Error title when GitHub stopped answering because too many checks were made.")

			case .githubNoRelease:
				return NSLocalizedString("GitHubNoReleaseError", value: "No release found", comment: "Error title when a GitHub repository has no stable release.")

			case .githubUnreachable:
				return NSLocalizedString("GitHubUnreachableError", value: "GitHub could not be reached", comment: "Error title when GitHub could not be contacted.")

			case .githubVersionUnusable:
				return NSLocalizedString("GitHubVersionUnusableError", value: "Release version cannot be compared", comment: "Error title when the version of a GitHub release cannot be compared with the installed version.")

			case .custom(let title, _):
				return title
		}
	}
	
	var errorDescription: String? {
		localizedDescription
	}
	
	var failureReason: String? {
		switch self {
		case .updateInfoUnavailable:
			return NSLocalizedString("UpdateInfoUnavailableErrorFailureReason", comment: "Error message stating that update info could not be retrieved for a given app.")
			
		case .notManagedByHomebrew, .onlyInCatalog:
			return nil
			
		case .versionSchemeMismatch:
			return NSLocalizedString("VersionSchemeMismatchErrorFailureReason", value: "The Homebrew cask uses a different version numbering than this app, for example a release year. Tidemark cannot tell whether it is newer, so it does not report an update.", comment: "Explains why no update is reported when the cask and the app use different version schemes.")

		case .releaseNotesUnavailable:
			return NSLocalizedString("ReleaseNotesUnavailableErrorFailureReason", comment: "Error message that no release notes were found.")
			
		case .githubRateLimited(let resetDate):
			if let resetDate {
				return String(format: NSLocalizedString("GitHubRateLimitedErrorFailureReason", value: "GitHub allows 60 checks per hour without an account. Tidemark will try again after %@.", comment: "Explains the GitHub rate limit. The placeholder is the time when checks work again."), resetDate.formatted(date: .omitted, time: .shortened))
			}
			return NSLocalizedString("GitHubRateLimitedErrorFailureReasonNoTime", value: "GitHub allows 60 checks per hour without an account. Tidemark will try again later.", comment: "Explains the GitHub rate limit when the time it ends is unknown.")

		case .githubNoRelease(let repository):
			return String(format: NSLocalizedString("GitHubNoReleaseErrorFailureReason", value: "%@ has no published stable release, or the repository does not exist.", comment: "Explains a missing GitHub release. The placeholder is the repository as owner/repo."), repository)

		case .githubUnreachable:
			return NSLocalizedString("GitHubUnreachableErrorFailureReason", value: "Check your network connection. Tidemark will try again at the next update check.", comment: "Explains that GitHub could not be reached.")

		case .githubVersionUnusable(let tag):
			return String(format: NSLocalizedString("GitHubVersionUnusableErrorFailureReason", value: "The latest release is tagged “%@”, which Tidemark cannot compare with the installed version, so no update is reported.", comment: "Explains why a GitHub release is not compared. The placeholder is the release tag."), tag)

		case .custom(_ , let description):
			return description
		}
	}
	
	var recoverySuggestion: String? {
		switch self {
		case .updateInfoUnavailable:
			return nil
			
		case .notManagedByHomebrew, .onlyInCatalog, .versionSchemeMismatch:
			return nil

		case .githubRateLimited, .githubNoRelease, .githubUnreachable, .githubVersionUnusable:
			return nil
			
		case .releaseNotesUnavailable:
			return nil
			
		case .custom(_ , _):
			return nil
		}
	}
}
