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
	var selection: URL?

	@ObservationIgnored private var store: AppDirectoryStore!

	init() {
		self.store = AppDirectoryStore(updateHandler: { [weak self] in
			DispatchQueue.main.async { self?.reload() }
		})
		self.reload()
	}

	var canRemoveSelection: Bool {
		self.selection.map { self.store.canRemove($0) } ?? false
	}

	func reload() {
		self.urls = self.store.URLs
		if let selection = self.selection, !self.urls.contains(selection) {
			self.selection = nil
		}
	}

	func removeSelection() {
		guard let selection = self.selection, self.store.canRemove(selection) else { return }
		self.store.remove(selection)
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
		VStack(alignment: .leading, spacing: 8) {
			Text(SettingsStrings.table("ivV-VN-4CO.title", "Check apps from:"))
			HStack {
				Text(NSLocalizedString("LocationColumnTitle", value: "Location", comment: "Header above the application directory names."))
				Spacer()
				Text(NSLocalizedString("AppCountColumnTitle", value: "App count", comment: "Header above the application counts."))
			}
			.font(.system(size: 11, weight: .semibold))
			.foregroundStyle(.secondary)
			.padding(.horizontal, 10)
			List(self.model.urls, id: \.self, selection: self.$model.selection) { url in
				LocationRow(url: url)
			}
			.listStyle(.inset)
			.clipShape(.rect(cornerRadius: Theme.Radius.card))
			ControlGroup {
				let add = NSLocalizedString("AddDirectoryAction", value: "Add directory", comment: "Accessible name and tooltip for adding an application directory.")
				let remove = NSLocalizedString("RemoveDirectoryAction", value: "Remove selected directory", comment: "Accessible name and tooltip for removing an application directory.")
				Button { self.model.addDirectories() } label: { Image(systemName: "plus") }
					.help(add)
					.accessibilityLabel(add)
				Button { self.model.removeSelection() } label: { Image(systemName: "minus") }
					.disabled(!self.model.canRemoveSelection)
					.help(remove)
					.accessibilityLabel(remove)
			}
			.fixedSize()
			.accessibilityElement(children: .contain)
			.accessibilityLabel(NSLocalizedString("DirectoryActionsAccessibilityLabel", value: "Application directory actions", comment: "Accessible name for the add and remove directory controls."))
			.accessibilityHint(NSLocalizedString("DirectoryActionsAccessibilityHelp", value: "Add a directory or remove the selected directory.", comment: "Accessible help for the add and remove directory controls."))
		}
		.padding(20)
		.onAppear { self.model.reload() }
	}
}

private struct LocationRow: View {
	let url: URL
	@State private var count: Int?

	var body: some View {
		let isReachable = (try? self.url.checkResourceIsReachable()) == true
		HStack(spacing: 8) {
			Group {
				if isReachable {
					Image(nsImage: NSWorkspace.shared.icon(forFile: self.url.relativePath)).resizable()
				} else {
					Image(systemName: "exclamationmark.triangle").resizable().scaledToFit()
				}
			}
			.frame(width: 18, height: 18)
			.accessibilityHidden(true)
			Text(LocationsModel.displayName(for: self.url))
				.foregroundStyle(isReachable ? .primary : .secondary)
				.lineLimit(1)
				.truncationMode(.middle)
				.help(self.url.relativePath)
				.accessibilityHint(self.url.relativePath)
			Spacer()
			if let count {
				let label = String.localizedStringWithFormat(NSLocalizedString("AppCountTooltip", value: "%d apps", comment: "Tooltip and accessibility value for the number of apps in a directory."), count)
				Text(count, format: .number)
					.monospacedDigit()
					.foregroundStyle(.secondary)
					.help(label)
					.accessibilityLabel(label)
			} else {
				ProgressView().controlSize(.small)
			}
		}
		.padding(.vertical, 3)
		.task(id: self.url) {
			let url = self.url
			self.count = await Task.detached { BundleCollector.collectBundles(at: url).count }.value
		}
	}
}
