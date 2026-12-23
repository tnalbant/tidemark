//
//  AppCommands.swift
//  Latest
//

import SwiftUI

/// The commands for one app, shared by the context menu of the list and the menu of the detail column.
///
/// This is a function and not a view with an `App` property: SwiftUI compares a class property by its address and
/// could keep showing the commands of an earlier snapshot of the app.
@MainActor @ViewBuilder
func appCommands(for app: App, model: AppListModel) -> some View {
	if app.canSnooze {
		Menu(SnoozeText.snooze) {
			ForEach(SnoozedUpdates.Duration.allCases, id: \.self) { duration in
				Button(duration.title) { model.snooze(app, for: duration) }
			}
		}
	} else if app.isSnoozed && app.updateAvailable && !app.isIgnored {
		Button(SnoozeText.cancel) { model.cancelSnooze(for: app) }
	}
	if app.updateAvailable && app.isVersionSkipped {
		Button(MenuTitle.unskip) { model.unskipVersion(of: app) }
	} else if app.updateAvailable {
		Button(MenuTitle.skip) { model.skipVersion(of: app) }
	}
	if app.isIgnored {
		Button(MenuTitle.unignore) { model.setIgnored(false, for: app) }
	} else {
		Button(MenuTitle.ignore) { model.setIgnored(true, for: app) }
	}
	Divider()
	Button(NSLocalizedString("OpenAction", comment: "Action to open a given app.")) { model.open(app) }
	Button(NSLocalizedString("RevealAction", comment: "Revea in Finder Row action")) { model.reveal(app) }
}

/// How the user put an app or its update aside.
enum PutAside: Equatable {
	case ignored
	case skipped(version: String)
	case snoozed(until: Date)

	init?(_ app: App) {
		if app.isIgnored {
			self = .ignored
		} else if app.updateAvailable, app.isVersionSkipped {
			self = .skipped(version: app.remoteVersion.map(UpdateLog.versionString(_:)) ?? "")
		} else if app.updateAvailable, app.isSnoozed, let until = app.snoozedUntil {
			self = .snoozed(until: until)
		} else {
			return nil
		}
	}

	var text: String {
		switch self {
		case .ignored: NSLocalizedString("IgnoredAppNote", value: "You ignore this app", comment: "Note in the version card of an app the user ignores.")
		case .skipped(let version): String(format: NSLocalizedString("SkippedVersionNote", value: "%@ skipped", comment: "Shown next to the version of an app whose new version the user skipped. The placeholder is the skipped version. Keep it short."), version)
		case .snoozed(let until): SnoozeText.untilLong(until)
		}
	}

	/// The title of the command that takes it back.
	var undoTitle: String {
		switch self {
		case .ignored: MenuTitle.unignore
		case .skipped: MenuTitle.unskip
		case .snoozed: SnoozeText.cancel
		}
	}

	@MainActor func undo(for app: App, model: AppListModel) {
		switch self {
		case .ignored: model.setIgnored(false, for: app)
		case .skipped: model.unskipVersion(of: app)
		case .snoozed: model.cancelSnooze(for: app)
		}
	}
}
