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
			
		case .notManagedByHomebrew:
			return nil
			
		case .releaseNotesUnavailable:
			return nil
			
		case .custom(_ , _):
			return nil
		}
	}
}
