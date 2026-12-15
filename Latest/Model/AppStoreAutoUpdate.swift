//
//  AppStoreAutoUpdate.swift
//  Latest
//

import AppKit

/// The Mac App Store's own automatic updates.
///
/// When they are on, the App Store installs updates of App Store apps in the background and asks for no password.
/// Tidemark only reads the setting and points the user to it: the setting lives in App Store > Settings and is
/// stored system-wide, so changing it needs an administrator.
enum AppStoreAutoUpdate {

	enum State: Equatable {
		case on
		case off
		/// The setting was never stored, or holds a value that cannot be read.
		case unknown
	}

	private static let domain = "com.apple.commerce" as CFString
	private static let key = "AutoUpdate" as CFString
	private static let appStoreIdentifier = "com.apple.AppStore"

	/// The App Store's updates page, where all waiting updates can be installed with one click.
	static let updatesPageURL = URL(string: "macappstore://showUpdatesPage")!

	/// The current state of the setting.
	static var state: State {
		CFPreferencesAppSynchronize(self.domain)
		return self.state(from: CFPreferencesCopyAppValue(self.key, self.domain))
	}

	/// Whether a configuration profile sets the value, so the user cannot change it.
	static var isManaged: Bool {
		CFPreferencesAppValueIsForced(self.key, self.domain)
	}

	/// Reads a stored preference value.
	static func state(from value: Any?) -> State {
		switch value {
		case let number as NSNumber:
			return number.boolValue ? .on : .off
		case let string as String:
			switch string.trimmingCharacters(in: .whitespaces).lowercased() {
			case "1", "true", "yes": return .on
			case "0", "false", "no": return .off
			default: return .unknown
			}
		default:
			return .unknown
		}
	}

	/// Opens the App Store's updates page.
	static func openUpdatesPage() {
		NSWorkspace.shared.open(self.updatesPageURL)
	}

	/// Opens the App Store, whose settings hold the automatic updates switch.
	static func openAppStore() {
		guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: self.appStoreIdentifier) else { return }
		NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
	}

	/// The visible apps whose update is installed through the App Store.
	static func appsWithUpdates(in provider: AppProviding) -> [App] {
		provider.visibleAppsWithUpdates.filter { $0.source == .appStore }
	}
}

// MARK: - Texts

extension AppStoreAutoUpdate {

	static var title: String {
		NSLocalizedString("AppStoreAutoUpdateTitle", value: "App Store automatic updates", comment: "Label of the row showing whether the App Store installs updates by itself.")
	}

	static func valueText(for state: State) -> String {
		switch state {
		case .on: NSLocalizedString("AppStoreAutoUpdateOn", value: "On", comment: "Value shown when the App Store's automatic updates are on.")
		case .off: NSLocalizedString("AppStoreAutoUpdateOff", value: "Off", comment: "Value shown when the App Store's automatic updates are off.")
		case .unknown: NSLocalizedString("AppStoreAutoUpdateUnknown", value: "Unknown", comment: "Value shown when the state of the App Store's automatic updates cannot be read.")
		}
	}

	static func noteText(for state: State, isManaged: Bool) -> String {
		if isManaged {
			return NSLocalizedString("AppStoreAutoUpdateManagedNote", value: "Your organization manages this setting.", comment: "Note shown when a configuration profile sets the App Store's automatic updates.")
		}
		if state == .on {
			return NSLocalizedString("AppStoreAutoUpdateOnNote", value: "The App Store updates its apps in the background without asking for a password.", comment: "Note shown when the App Store's automatic updates are on.")
		}
		return NSLocalizedString("AppStoreAutoUpdateOffNote", value: "Turn on App Store > Settings > Automatic Updates to have App Store apps updated in the background without a password.", comment: "Note shown when the App Store's automatic updates are off or unknown, telling where to turn them on.")
	}

	/// Whether to offer opening the App Store to turn the setting on.
	static func offersToOpenAppStore(for state: State, isManaged: Bool) -> Bool {
		!isManaged && state != .on
	}

	static var openAppStoreTitle: String {
		NSLocalizedString("AppStoreAutoUpdateOpenAction", value: "Open App Store", comment: "Button opening the App Store so its automatic updates can be turned on.")
	}
}
