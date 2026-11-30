//
//  LatestError.swift
//  Latest
//
//  Created by Max Langer on 08.01.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

/// Provides errors within the app's error domain.
enum LatestError: LocalizedError, Equatable {
	
	/// The update info for a given app could not be loaded.
	case updateInfoUnavailable
	
	/// The app is not managed by Homebrew, so no update check applies.
	case notManagedByHomebrew

	/// The app and the Homebrew cask number their releases differently (e.g. a release year versus a
	/// version), so they cannot be compared and no update is reported.
	case versionSchemeMismatch

	/// An error to be used when no release notes were found for a given app.
	case releaseNotesUnavailable

	case custom(title: String, description: String?)
	
	
	// MARK: - Localized Error Protocol
	
	/// The localized description of the error.
	var localizedDescription: String {
		switch self {
			case .updateInfoUnavailable:
				return NSLocalizedString("UpdateInfoUnavailableError", comment: "Short description of error stating that update info could not be retrieved for a given app.")

			case .notManagedByHomebrew:
				return NSLocalizedString("NotManagedByHomebrewError", value: "Not managed by Homebrew", comment: "Internal result for apps that have no Homebrew cask.")
				
			case .versionSchemeMismatch:
				return NSLocalizedString("VersionSchemeMismatchError", value: "Version numbers cannot be compared with Homebrew", comment: "Shown for apps whose Homebrew cask numbers releases differently than the app itself, so no update is reported.")

			case .releaseNotesUnavailable:
				return NSLocalizedString("ReleaseNotesUnavailableError", comment: "Short description of error that no release notes were found.")
			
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
			
		case .notManagedByHomebrew:
			return nil
			
		case .versionSchemeMismatch:
			return NSLocalizedString("VersionSchemeMismatchErrorFailureReason", value: "The Homebrew cask uses a different version numbering than this app, for example a release year. Tidemark cannot tell whether it is newer, so it does not report an update.", comment: "Explains why no update is reported when the cask and the app use different version schemes.")

		case .releaseNotesUnavailable:
			return NSLocalizedString("ReleaseNotesUnavailableErrorFailureReason", comment: "Error message that no release notes were found.")
			
		case .custom(_ , let description):
			return description
		}
	}
	
	var recoverySuggestion: String? {
		switch self {
		case .updateInfoUnavailable:
			return nil
			
		case .notManagedByHomebrew, .versionSchemeMismatch:
			return nil
			
		case .releaseNotesUnavailable:
			return nil
			
		case .custom(_ , _):
			return nil
		}
	}
}
