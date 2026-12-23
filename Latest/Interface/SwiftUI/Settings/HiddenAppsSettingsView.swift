//
//  HiddenAppsSettingsView.swift
//  Latest
//

import SwiftUI

/// Something the user put aside, which can be brought back.
struct HiddenItem: Identifiable, Equatable {

	enum Kind: CaseIterable {
		case skipped, snoozed, ignored

		var title: String {
			switch self {
			case .skipped: NSLocalizedString("HiddenSkippedSection", value: "Skipped Versions", comment: "Settings section listing the versions the user skipped.")
			case .snoozed: NSLocalizedString("HiddenSnoozedSection", value: "Snoozed Updates", comment: "Settings section listing the updates the user snoozed.")
			case .ignored: NSLocalizedString("HiddenIgnoredSection", value: "Ignored Apps", comment: "Settings section listing the apps the user ignores.")
			}
		}
	}

	let kind: Kind
	let bundleIdentifier: String
	/// The name of the app, or its identifier if the app is not installed any more.
	let name: String
	/// The skipped version, or until when the update is snoozed.
	let detail: String?
	/// Where the app is, or `nil` if it is not installed any more.
	var path: String? = nil

	var id: String { "\(self.kind)|\(self.bundleIdentifier)" }

	/// Everything that is put aside, sorted by name within each kind.
	static func all(names: [String: String], paths: [String: String] = [:], skipped: [String: String], snoozed: [String: Date], ignored: some Collection<String>) -> [HiddenItem] {
		func name(_ identifier: String) -> String { names[identifier] ?? identifier }
		let items = skipped.map { HiddenItem(kind: .skipped, bundleIdentifier: $0.key, name: name($0.key), detail: $0.value) }
			+ snoozed.map { HiddenItem(kind: .snoozed, bundleIdentifier: $0.key, name: name($0.key), detail: SnoozeText.until($0.value)) }
			+ ignored.map { HiddenItem(kind: .ignored, bundleIdentifier: $0, name: name($0), detail: nil) }
		let located = items.map { item in
			var item = item
			item.path = paths[item.bundleIdentifier]
			return item
		}
		return located.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
	}
}

/// Lists what the user skipped, snoozed or ignored, and brings it back.
struct HiddenAppsSettingsView: View {
	@State private var items = [HiddenItem]()

	var body: some View {
		Group {
			if self.items.isEmpty {
				ContentUnavailableView(
					NSLocalizedString("HiddenEmptyTitle", value: "Nothing Hidden", comment: "Title of the empty settings tab for skipped, snoozed and ignored apps."),
					systemImage: "eye",
					description: Text(NSLocalizedString("HiddenEmptyDescription", value: "Versions you skip, updates you snooze and apps you ignore are listed here.", comment: "Description of the empty settings tab for skipped, snoozed and ignored apps."))
				)
			} else {
				Form {
					ForEach(HiddenItem.Kind.allCases, id: \.self) { kind in
						let items = self.items.filter { $0.kind == kind }
						if !items.isEmpty {
							Section(kind.title) {
								ForEach(items) { item in self.row(item) }
							}
						}
					}
				}
				.formStyle(.grouped)
			}
		}
		.onAppear { self.reload() }
		.onReceive(NotificationCenter.default.publisher(for: .snoozedUpdatesDidChange).receive(on: RunLoop.main)) { _ in self.reload() }
		.onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in self.reload() }
	}

	private func row(_ item: HiddenItem) -> some View {
		LabeledContent {
			Button(NSLocalizedString("BringBackAction", value: "Bring Back", comment: "Button that undoes skipping, snoozing or ignoring an app.")) { self.bringBack(item) }
				.buttonStyle(.quiet)
				.accessibilityLabel(String(format: NSLocalizedString("BringBackAccessibilityLabel", value: "Bring back %@", comment: "Accessibility label of the button that undoes skipping, snoozing or ignoring an app. The placeholder is the app name."), item.name))
		} label: {
			HStack(spacing: 10) {
				if let path = item.path {
					FileIconView(path: path, size: 28)
				} else {
					Image(systemName: "app.dashed")
						.font(.system(size: 20))
						.foregroundStyle(.secondaryText)
						.frame(width: 28, height: 28)
						.accessibilityHidden(true)
				}
				VStack(alignment: .leading, spacing: 1) {
					Text(item.name)
					if let detail = item.detail {
						Text(detail).font(.system(size: 11)).foregroundStyle(.secondaryText)
					}
				}
			}
		}
	}

	private func bringBack(_ item: HiddenItem) {
		switch item.kind {
		case .skipped: SkippedVersions.reset(for: item.bundleIdentifier)
		case .snoozed: SnoozedUpdates.cancel(item.bundleIdentifier)
		case .ignored: UpdateCheckCoordinator.shared.stopIgnoring(item.bundleIdentifier)
		}
		self.reload()
	}

	private func reload() {
		let apps = UpdateCheckCoordinator.shared.installedApps
		let names = Dictionary(apps.map { ($0.bundleIdentifier, $0.name) }, uniquingKeysWith: { first, _ in first })
		let paths = Dictionary(apps.map { ($0.bundleIdentifier, $0.fileURL.path) }, uniquingKeysWith: { first, _ in first })
		let items = HiddenItem.all(names: names, paths: paths, skipped: SkippedVersions.all(), snoozed: SnoozedUpdates.all(), ignored: AppDataStore.ignoredBundleIdentifiers)
		if items != self.items { self.items = items }
	}
}
