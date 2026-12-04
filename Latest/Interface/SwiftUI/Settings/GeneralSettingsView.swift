//
//  GeneralSettingsView.swift
//  Latest
//

import SwiftUI

/// Translations of the settings texts, kept under their original identifiers in the `Main` strings table.
enum SettingsStrings {
	static func table(_ key: String, _ value: String) -> String {
		Bundle.main.localizedString(forKey: key, value: value, table: "Main")
	}
}

struct GeneralSettingsView: View {
	@State private var includesLimited = false
	@State private var includesUnsupported = false

	var body: some View {
		Form {
			Section {
				Toggle(SettingsStrings.table("Ntm-I4-heJ.title", "Apps with limited support"), isOn: self.$includesLimited)
				Toggle(SettingsStrings.table("HfB-8a-u7P.title", "Unsupported apps"), isOn: self.$includesUnsupported)
			} header: {
				Text(SettingsStrings.table("Aeb-LJ-TzL.title", "Include:"))
			} footer: {
				Text(SettingsStrings.table("Mdn-MF-57Q.title", "Show apps without any available update information."))
					.foregroundStyle(.secondary)
			}
		}
		.formStyle(.grouped)
		.onAppear { self.reload() }
		// The same settings can change from the sidebar while this window is open.
		.onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in self.reload() }
		.onChange(of: self.includesLimited) { _, value in
			if value != AppListSettings.shared.includeAppsWithLimitedSupport {
				AppListSettings.shared.includeAppsWithLimitedSupport = value
			}
		}
		.onChange(of: self.includesUnsupported) { _, value in
			if value != AppListSettings.shared.includeUnsupportedApps {
				AppListSettings.shared.includeUnsupportedApps = value
			}
		}
	}

	private func reload() {
		let settings = AppListSettings.shared
		if self.includesLimited != settings.includeAppsWithLimitedSupport { self.includesLimited = settings.includeAppsWithLimitedSupport }
		if self.includesUnsupported != settings.includeUnsupportedApps { self.includesUnsupported = settings.includeUnsupportedApps }
	}
}
