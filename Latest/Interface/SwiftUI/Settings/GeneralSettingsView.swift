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
	@State private var checksForTidemark = false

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
			if SelfUpdater.shared.isAvailable {
				Section {
					Toggle(NSLocalizedString("SelfUpdateToggle", value: "Check for new versions of Tidemark", comment: "Settings toggle that lets Tidemark look for updates of itself."), isOn: self.$checksForTidemark)
					LabeledContent(String(format: NSLocalizedString("SelfUpdateVersion", value: "Version %@", comment: "Label in the settings showing the installed version of Tidemark."), Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")) {
						Button(NSLocalizedString("SelfUpdateCheckNow", value: "Check Now", comment: "Settings button that checks for a new version of Tidemark itself.")) { SelfUpdater.shared.checkForUpdates() }
					}
				} header: {
					Text(verbatim: "Tidemark")
				}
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
		.onChange(of: self.checksForTidemark) { _, value in
			if value != SelfUpdater.shared.checksAutomatically { SelfUpdater.shared.checksAutomatically = value }
		}
		.onChange(of: self.includesUnsupported) { _, value in
			if value != AppListSettings.shared.includeUnsupportedApps {
				AppListSettings.shared.includeUnsupportedApps = value
			}
		}
	}

	private func reload() {
		let settings = AppListSettings.shared
		if self.checksForTidemark != SelfUpdater.shared.checksAutomatically { self.checksForTidemark = SelfUpdater.shared.checksAutomatically }
		if self.includesLimited != settings.includeAppsWithLimitedSupport { self.includesLimited = settings.includeAppsWithLimitedSupport }
		if self.includesUnsupported != settings.includeUnsupportedApps { self.includesUnsupported = settings.includeUnsupportedApps }
	}
}
