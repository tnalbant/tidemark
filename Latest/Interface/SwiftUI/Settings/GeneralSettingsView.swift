//
//  GeneralSettingsView.swift
//  Latest
//

import ServiceManagement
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
	@State private var showsInMenuBar = false
	@State private var opensAtLogin = false

	var body: some View {
		Form {
			Section {
				Toggle(NSLocalizedString("ShowInMenuBar", value: "Show Tidemark in the menu bar", comment: "Settings checkbox for the menu bar item."), isOn: Binding(get: { self.showsInMenuBar }, set: { value in
					self.showsInMenuBar = value
					AutomationSettings.showInMenuBar = value
				}))
				Toggle(NSLocalizedString("OpenAtLogin", value: "Open Tidemark at login", comment: "Settings checkbox for the login item."), isOn: Binding(get: { self.opensAtLogin }, set: { self.opensAtLogin = LoginItem.set($0) }))
				if SelfUpdater.shared.isAvailable {
					Toggle(NSLocalizedString("SelfUpdateToggle", value: "Check for new versions of Tidemark", comment: "Settings toggle that lets Tidemark look for updates of itself."), isOn: self.$checksForTidemark)
				}
				LabeledContent(String(format: NSLocalizedString("SelfUpdateVersion", value: "Version %@", comment: "Label in the settings showing the installed version of Tidemark."), Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")) {
					if SelfUpdater.shared.isAvailable {
						Button(NSLocalizedString("SelfUpdateCheckNow", value: "Check Now", comment: "Settings button that checks for a new version of Tidemark itself.")) { SelfUpdater.shared.checkForUpdates() }
							.buttonStyle(.quiet)
					}
				}
			} header: {
				Text(verbatim: "Tidemark")
			} footer: {
				SettingsNote(NSLocalizedString("MenuBarNote", value: "The menu bar item shows the number of available updates and stays available after the window is closed.", comment: "Explanation below the menu bar setting."))
			}
			Section {
				Toggle(SettingsStrings.table("Ntm-I4-heJ.title", "Apps with limited support"), isOn: self.$includesLimited)
				Toggle(SettingsStrings.table("HfB-8a-u7P.title", "Unsupported apps"), isOn: self.$includesUnsupported)
			} header: {
				Text(NSLocalizedString("ListedAppsSection", value: "Show in the List", comment: "Settings section title above the kinds of apps the list shows."))
			} footer: {
				SettingsNote(NSLocalizedString("ListedAppsNote", value: "Limited support: Tidemark finds new versions, but the information can be incomplete. Unsupported: no source tells Tidemark about new versions.", comment: "Explanation below the settings for the kinds of apps the list shows."))
			}
		}
		.formStyle(.grouped)
		.onAppear { self.reload() }
		// The same settings can change from the sidebar while this window is open.
		.onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in self.reload() }
		// The login item can also change in System Settings.
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in self.reload() }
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
		self.showsInMenuBar = AutomationSettings.showInMenuBar
		self.opensAtLogin = LoginItem.isEnabled
		if self.checksForTidemark != SelfUpdater.shared.checksAutomatically { self.checksForTidemark = SelfUpdater.shared.checksAutomatically }
		if self.includesLimited != settings.includeAppsWithLimitedSupport { self.includesLimited = settings.includeAppsWithLimitedSupport }
		if self.includesUnsupported != settings.includeUnsupportedApps { self.includesUnsupported = settings.includeUnsupportedApps }
	}
}

/// Opens Tidemark at login.
@MainActor
enum LoginItem {

	static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

	/// Adds or removes the login item and tells the user if macOS refuses or wants an approval. Returns what the setting is now.
	static func set(_ value: Bool) -> Bool {
		let service = SMAppService.mainApp
		do {
			if value { try service.register() } else { try service.unregister() }
		} catch {
			self.presentError(error)
			return service.status == .enabled
		}
		if service.status == .requiresApproval { self.presentApprovalNotice() }
		return value
	}

	private static func presentError(_ error: Error) {
		let alert = NSAlert()
		alert.messageText = NSLocalizedString("LoginItemErrorTitle", value: "Could not change the login item", comment: "Alert title when registering or unregistering the login item fails.")
		alert.informativeText = error.localizedDescription
		alert.alertStyle = .warning
		alert.runModal()
	}

	private static func presentApprovalNotice() {
		let alert = NSAlert()
		alert.messageText = NSLocalizedString("LoginItemApprovalTitle", value: "Approval required", comment: "Alert title when macOS requires approval for the login item.")
		alert.informativeText = NSLocalizedString("LoginItemApprovalMessage", value: "Allow Tidemark in System Settings › General › Login Items to open it at login.", comment: "Alert message explaining how to approve the login item.")
		alert.addButton(withTitle: NSLocalizedString("OpenSystemSettings", value: "Open System Settings", comment: "Button opening the login items settings."))
		alert.addButton(withTitle: NSLocalizedString("Later", value: "Later", comment: "Button dismissing the login item approval alert."))
		if alert.runModal() == .alertFirstButtonReturn {
			SMAppService.openSystemSettingsLoginItems()
		}
	}
}
