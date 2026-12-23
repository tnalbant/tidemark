//
//  LocationsSettingsView.swift
//  Latest
//

import SwiftUI
import Observation

/// The watched application folders.
@MainActor @Observable
final class LocationsModel {
	private(set) var urls: [URL] = []

	@ObservationIgnored private var store: AppDirectoryStore!

	init() {
		self.store = AppDirectoryStore(updateHandler: { [weak self] in
			DispatchQueue.main.async { self?.reload() }
		})
		self.reload()
	}

	func reload() {
		self.urls = self.store.URLs
	}

	/// Only folders the user added can be removed.
	func canRemove(_ url: URL) -> Bool {
		self.store.canRemove(url)
	}

	func remove(_ url: URL) {
		self.store.remove(url)
		self.reload()
	}

	func addDirectories() {
		guard let window = NSApp.keyWindow else { return }
		let panel = NSOpenPanel()
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.beginSheetModal(for: window) { response in
			guard response == .OK else { return }
			MainActor.assumeIsolated {
				panel.urls.forEach { self.store.add($0) }
				self.reload()
			}
		}
	}

	nonisolated static func displayName(for url: URL) -> String {
		let standardized = url.standardizedFileURL
		if standardized.path == "/Applications" {
			let format = NSLocalizedString("SystemApplicationsLocationWithPath", value: "System applications (%@)", comment: "User-friendly name and visible path for /Applications. The placeholder is the path.")
			return String.localizedStringWithFormat(format, "/Applications")
		}
		if let userApplications = FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask).first,
		   standardized.path == userApplications.standardizedFileURL.path {
			let format = NSLocalizedString("UserApplicationsLocationWithPath", value: "User applications (%@)", comment: "User-friendly name and visible path for ~/Applications. The placeholder is the path.")
			return String.localizedStringWithFormat(format, "~/Applications")
		}
		return url.lastPathComponent
	}
}

struct LocationsSettingsView: View {
	@State private var model = LocationsModel()

	var body: some View {
		Form {
			Section {
				ForEach(self.model.urls, id: \.self) { url in
					LocationRow(url: url, remove: self.model.canRemove(url) ? { self.model.remove(url) } : nil)
				}
				Button(NSLocalizedString("AddFolderAction", value: "Add Folder…", comment: "Settings button that opens a panel to choose another folder with apps.")) { self.model.addDirectories() }
					.buttonStyle(.quiet)
			} header: {
				Text(NSLocalizedString("AppFoldersSection", value: "App Folders", comment: "Settings section title above the folders Tidemark looks for apps in."))
			} footer: {
				SettingsNote(NSLocalizedString("AppFoldersNote", value: "Tidemark checks the apps in these folders and in the folders inside them.", comment: "Explanation below the folders Tidemark looks for apps in."))
			}
		}
		.formStyle(.grouped)
		.onAppear { self.model.reload() }
	}
}

private struct LocationRow: View {
	let url: URL
	/// Takes the folder off the list. `nil` for the folders that are always checked.
	let remove: (() -> Void)?
	@State private var count: Int?

	var body: some View {
		let isReachable = (try? self.url.checkResourceIsReachable()) == true
		let name = LocationsModel.displayName(for: self.url)
		LabeledContent {
			HStack(spacing: 10) {
				if !isReachable {
					Text(NSLocalizedString("FolderMissing", value: "Not found", comment: "Shown next to an app folder that does not exist or cannot be opened right now."))
						.foregroundStyle(.warningText)
				} else if let count {
					Text(String.localizedStringWithFormat(NSLocalizedString("AppCountTooltip", value: "%d apps", comment: "Tooltip and accessibility value for the number of apps in a directory."), count))
						.monospacedDigit()
						.foregroundStyle(.secondaryText)
				} else {
					ProgressView().controlSize(.small)
				}
				if let remove {
					Button(NSLocalizedString("RemoveFolderAction", value: "Remove", comment: "Settings button that takes a folder off the list of app folders. The folder itself stays."), action: remove)
						.buttonStyle(.quiet)
						.accessibilityLabel(String(format: NSLocalizedString("RemoveFolderAccessibilityLabel", value: "Remove %@", comment: "Accessibility label of the button that takes a folder off the list of app folders. The placeholder is the name of the folder."), name))
				}
			}
		} label: {
			HStack(spacing: 10) {
				Image(systemName: isReachable ? "folder" : "exclamationmark.triangle")
					.foregroundStyle(isReachable ? .secondaryText : .warningText)
					.frame(width: 20)
					.accessibilityHidden(true)
				Text(name)
					.lineLimit(1)
					.truncationMode(.middle)
					.help(self.url.relativePath)
					.accessibilityHint(self.url.relativePath)
			}
		}
		.task(id: self.url) {
			let url = self.url
			self.count = await Task.detached { BundleCollector.collectBundles(at: url).count }.value
		}
	}
}
