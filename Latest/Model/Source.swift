//
//  Source.swift
//  Latest
//
//  Created by Max Langer on 14.03.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

import AppKit

extension App {
	
	/// The source of update information.
	enum Source: String, Equatable {
		/// No known source had information about this app. It is unsupported by the update checker.
		case none
		
		/// The Sparkle Updater is the update source.
		case sparkle
		
		/// The Mac App Store is the app source; updates are checked, and installed in the App Store app.
		case appStore
		
		/// Homebrew is the update source.
		case homebrew
		
		/// The app's own update feed is the update source.
		case vendor

		/// A GitHub repository the user attached is the update source. Updates open the release page.
		case github

		/// The icon representing the source.
		var sourceIcon: NSImage? {
			switch self {
			case .none, .vendor, .github:
				return nil
			case .sparkle:
				return NSImage(named: "sparkle")
			case .appStore:
				return NSImage(named: "appstore")
			case .homebrew:
				return NSImage(named: "brew")
			}
		}

		/// The name shown next to an app to indicate where its updates come from.
		var badgeName: String? {
			switch self {
			case .none:
				return nil
			case .sparkle:
				return NSLocalizedString("SparkleSource", value: "Sparkle", comment: "Source badge for apps updated through Sparkle.")
			case .appStore:
				return NSLocalizedString("AppStoreSource", comment: "The source name of apps loaded from the App Store.")
			case .homebrew:
				return NSLocalizedString("HomebrewSource", value: "Homebrew", comment: "The source name of apps checked via the Homebrew package manager.")
			case .vendor:
				return NSLocalizedString("VendorSource", value: "App", comment: "Source badge for apps that publish their own update feed.")
			case .github:
				return NSLocalizedString("GitHubSource", value: "GitHub", comment: "Source badge for apps checked through a GitHub repository.")
			}
		}
		
		/// The name of the source.
		var sourceName: String? {
			switch self {
			case .none:
				return nil
			case .sparkle:
				return NSLocalizedString("WebSource", comment: "The source name for apps loaded from third-party websites.")
			case .appStore:
				return NSLocalizedString("AppStoreSource", comment: "The source name of apps loaded from the App Store.")
			case .homebrew:
				return NSLocalizedString("HomebrewSource", value: "Homebrew", comment: "The source name for apps checked via the Homebrew package manager.")
			case .vendor:
				return NSLocalizedString("VendorSource", value: "App", comment: "The source name for apps checked via their own update feed.")
			case .github:
				return NSLocalizedString("GitHubSource", value: "GitHub", comment: "The source name for apps checked through a GitHub repository.")
			}
		}
	}
}

// MARK: - Support State

extension App.Source {
	/// Possible states for whether a source is supported by the app.
	enum SupportState {
		/// The source is fully supported, including in-app updates.
		case full
		
		/// There is some update information available, but it may be incomplete. In-app updates do not work.
		case limited
		
		/// The source is unknown and no update information is available.
		case none
	}
	
	/// Whether the source is supported by the app.
	var supportState: SupportState {
		switch self {
		case .none:
			return .none
		case .sparkle:
			return .full
		case .homebrew, .vendor, .appStore, .github:
			return .limited
		}
	}
}


// MARK: Accessors

extension App.Source.SupportState {
	/// Returns an image using the system status indicator (colored dot) for the given status.
	var statusImage: NSImage {
		let name = switch self {
		case .full: NSImage.statusAvailableName
		case .limited: NSImage.statusPartiallyAvailableName
		case .none: NSImage.statusUnavailableName
		}
		
		return NSImage(named: name)!
	}
	
	/// Returns a label briefly describing the given status.
	var label: String {
		switch self {
		case .full: NSLocalizedString("SupportedLabel", comment: "A label used for apps which are fully supported by Latest.")
		case .limited: NSLocalizedString("LimitedSupportLabel", comment: "A label used for apps which are partially supported by Latest.")
		case .none: NSLocalizedString("UnsupportedLabel", comment: "A label used for apps which are not supported by Latest.")
		}
	}
	
	/// A more compact version of the label describing the given status.
	var compactLabel: String {
		switch self {
		case .full: NSLocalizedString("SupportedCompactLabel", comment: "A compact label used for apps which are fully supported by Latest.")
		case .limited: NSLocalizedString("LimitedSupportCompactLabel", comment: "A compact label used for apps which are partially supported by Latest.")
		case .none: NSLocalizedString("UnsupportedCompactLabel", comment: "A compact label used for apps which are not supported by Latest.")
		}
	}
}
