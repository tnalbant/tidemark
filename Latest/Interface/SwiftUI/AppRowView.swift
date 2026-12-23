//
//  AppRowView.swift
//  Latest
//

import SwiftUI

extension App {
	/// The title of the update command, naming the external updater if there is one.
	var updateTitle: String {
		if let updater = self.externalUpdaterName {
			return String(format: NSLocalizedString("ExternalUpdateAction", comment: "Action to update a given app outside of Latest. The placeholder is filled with the name of the external updater. (App Store, App Name)"), updater)
		}
		return NSLocalizedString("UpdateAction", comment: "Action to update a given app.")
	}
}

struct AppIconView: View {
	let app: App
	let size: CGFloat
	@State private var icon: NSImage?

	var body: some View {
		Group {
			if let icon = self.icon {
				Image(nsImage: icon).resizable().interpolation(.high)
			} else {
				Color.clear
			}
		}
		.frame(width: self.size, height: self.size)
		.accessibilityHidden(true)
		.task(id: self.app.iconCacheKey) {
			IconCache.shared.icon(for: self.app) { self.icon = $0 }
		}
	}
}

struct AppRowView: View {
	let row: AppRow
	let query: String

	private static let dateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.timeStyle = .none
		formatter.dateStyle = .short
		formatter.doesRelativeDateFormatting = true
		return formatter
	}()

	var body: some View {
		HStack(spacing: 10) {
			AppIconView(app: self.row.app, size: 36)
			VStack(alignment: .leading, spacing: 2) {
				HStack(spacing: 6) {
					Text(self.name)
						.font(.system(size: 13, weight: .semibold))
						.foregroundStyle(Color(nsColor: Theme.Color.text))
						.lineLimit(1)
						.layoutPriority(1)
						.help(self.row.errorText ?? self.row.name)
					if self.row.isIntelOnly {
						Text(NSLocalizedString("IntelOnlyBadge", value: "Intel", comment: "Small badge in the app list for apps built only for Intel Macs."))
							.font(.system(size: 10, weight: .semibold))
							.foregroundStyle(Color(nsColor: Theme.Color.warningText))
							.padding(.horizontal, 6)
							.padding(.vertical, 1)
							.background(Color(nsColor: Theme.Color.warningText).opacity(0.12), in: .capsule)
							.fixedSize()
							.help(NSLocalizedString("IntelOnlyBadgeHelp", value: "Built only for Intel Macs", comment: "Tooltip of the Intel badge in the app list."))
					}
				}
				// The date gives way before the version numbers are cut off.
				ViewThatFits(in: .horizontal) {
					self.metadata(showingDate: true)
					self.metadata(showingDate: false)
				}
				.font(.system(size: 11.5))
				.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.accessibilityElement(children: .combine)
			.accessibilityHint(self.row.errorText ?? "")
			if self.row.updateAvailable && !self.row.isIgnored && self.row.snoozedUntil == nil {
				ActionButton(app: self.row.app, prominent: false)
			}
		}
		.padding(.vertical, 3)
	}

	private func metadata(showingDate: Bool) -> some View {
		HStack(spacing: 5) {
			Text(self.row.version)
				.monospacedDigit()
				.truncationMode(.middle)
				.help(self.versionHint)
			if showingDate, let date = self.row.date {
				Text("·")
				Text(Self.dateFormatter.string(from: date))
					.help(self.dateHint)
			}
			if let note = self.row.note {
				Text("·")
				Text(note)
					.truncationMode(.tail)
					.help(self.row.app.isProbablyOutdated ? CatalogText.explanation : note)
			}
			if let until = self.row.snoozedUntil {
				Text("·")
				Text(SnoozeText.until(until))
					.help(SnoozeText.untilLong(until))
			}
		}
		.lineLimit(1)
	}

	/// The name with the matching part of a search emphasized.
	private var name: AttributedString {
		var name = AttributedString(self.row.name)
		guard !self.query.isEmpty, let range = name.range(of: self.query, options: .caseInsensitive) else { return name }
		name.foregroundColor = Color(nsColor: Theme.Color.secondaryText)
		name[range].foregroundColor = Color(nsColor: Theme.Color.text)
		return name
	}

	private var versionHint: String {
		guard self.row.source == .homebrew && self.row.app.usesBuiltInUpdater else { return self.row.version }
		return NSLocalizedString("HomebrewBuiltInUpdateHint", value: "Tidemark installs this update directly through Homebrew.", comment: "Tooltip explaining an in-app Homebrew update.")
	}

	private var dateHint: String {
		if self.row.app.latestUpdateDate != nil {
			return NSLocalizedString("ReleaseDateTooltip", value: "Release date", comment: "Tooltip for a date supplied by the update source.")
		}
		return NSLocalizedString("FirstSeenDateTooltip", value: "Tidemark first saw this version on this date", comment: "Tooltip of the date column, shown when the update source does not provide a release date and the date therefore marks when the update was first seen.")
	}
}

/// Texts about apps that are only known from the Homebrew catalog.
enum CatalogText {
	static var explanation: String { NSLocalizedString("CatalogExplanation", value: "Tidemark cannot check this app itself. The Homebrew catalog lists a newer version.", comment: "Tool tip of apps that are probably outdated.") }
}

/// Texts of the snooze commands and status.
enum SnoozeText {
	static var snooze: String { NSLocalizedString("SnoozeMenu", value: "Snooze", comment: "Title of the menu that hides an available update for a while.") }
	static var cancel: String { NSLocalizedString("CancelSnoozeAction", value: "Cancel Snooze", comment: "Action that brings a snoozed update back immediately.") }

	/// The short badge text of a row, e.g. "Until 12 Dec".
	static func until(_ date: Date) -> String {
		String(format: NSLocalizedString("SnoozedUntilShort", value: "Until %@", comment: "Secondary text of a row whose update is snoozed. The placeholder is a short date like 12 Dec."), date.formatted(.dateTime.day().month(.abbreviated)))
	}

	/// The longer statement of the detail column, e.g. "Snoozed until 12 Dec 2026".
	static func untilLong(_ date: Date) -> String {
		String(format: NSLocalizedString("SnoozedUntilLong", value: "Snoozed until %@", comment: "Tool tip and detail text for a snoozed update. The placeholder is a date."), date.formatted(date: .abbreviated, time: .omitted))
	}
}

/// Titles of the row commands, translated under their original identifiers in the `Main` strings table.
enum MenuTitle {
	static var ignore: String { Bundle.main.localizedString(forKey: "PS4-wi-kF9.title", value: "Ignore", table: "Main") }
	static var unignore: String { Bundle.main.localizedString(forKey: "Ljr-hV-usc.title", value: "Don't Ignore", table: "Main") }
	static var skip: String { Bundle.main.localizedString(forKey: "Skp-v1-aBc.title", value: "Skip This Version", table: "Main") }
}
