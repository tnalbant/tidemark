//
//  MainWindowController+Toolbar.swift
//  Latest
//
//  Created by Max Langer on 11.10.25.
//  Copyright © 2025 Max Langer. All rights reserved.
//

import AppKit

extension MainWindowController: NSToolbarDelegate {
	
	// MARK: - Toolbar Delegate
	
	func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		var items: [NSToolbarItem.Identifier] = [
			.flexibleSpace,
			.progressIndicatorItem,
			.checkForUpdatesActionItem,
			.updateCountItem,
			.updateAllActionItem
		]
		
		// Items sit in sidebar
		items.append(.sidebarTrackingSeparator)
		
		return items
	}
	
	func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		toolbarDefaultItemIdentifiers(toolbar)
	}
	
	func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
		let item = NSToolbarItem(itemIdentifier: itemIdentifier)
		
		switch itemIdentifier {
		case .progressIndicatorItem:
			item.view = progressIndicator
		case .checkForUpdatesActionItem:
			item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
			item.toolTip = NSLocalizedString("CheckForUpdatesToolbarItemToolTip", comment: "Tool tip of a toolbar button that checks for updates")
			item.action = #selector(reload(_:))
		case .updateCountItem:
			item.view = updateCountToolbarView
		case .updateAllActionItem:
			item.image = NSImage(named: "custom.arrow.down.square.stack")
			item.label = NSLocalizedString("UpdateAllToolbarItemTitle", value: "Update All", comment: "Title of the toolbar button that updates all apps.")
			item.toolTip = NSLocalizedString("UpdateAllToolbarItemToolTip", comment: "Tool tip of a toolbar button that performs updates for all apps with update available")
			item.action = #selector(updateAll(_:))
		default:
			return nil
		}
		
		return item
	}
	
	/// Shows the number of visible updates next to the Update All icon.
	func updateUpdateAllToolbarItem() {
		let count = UpdateCheckCoordinator.shared.appProvider.visibleAppsWithUpdates.count
		let updateAllCount = UpdateCheckCoordinator.shared.appProvider.updatableApps.count
		self.updateCountLabel.stringValue = "\(count)"
		self.updateCountToolbarView.toolTip = count == 1
			? NSLocalizedString("ToolbarOneUpdate", value: "1 update available", comment: "Toolbar count tooltip when one update is available.")
			: String(format: NSLocalizedString("ToolbarUpdatesAvailable", value: "%d updates available", comment: "Toolbar count tooltip. The placeholder is the number of available updates."), count)

		guard let item = self.window?.toolbar?.items.first(where: { $0.itemIdentifier == .updateAllActionItem }) else { return }
		let label: String
		if updateAllCount > 0 {
			if updateAllCount == count {
				label = String(format: NSLocalizedString("UpdateAllToolbarItemCount", value: "Update All (%d)", comment: "Toolbar button title. The placeholder is the number of apps that can be updated."), updateAllCount)
			} else {
				label = String(format: NSLocalizedString("UpdateSomeAppsCount", value: "Update %d Apps", comment: "Toolbar button title shown when only some apps can be updated inside Latest. The placeholder is the number of apps."), updateAllCount)
			}
		} else {
			label = NSLocalizedString("UpdateAllToolbarItemTitle", value: "Update All", comment: "Title of the toolbar button that updates all apps.")
		}
		item.label = label
		item.toolTip = label
	}

}

extension NSToolbarItem.Identifier {
	/// The item showing the progress indicator.
	static let progressIndicatorItem = NSToolbarItem.Identifier("latest.reloadProgressIndicatorItem")

	/// Action for checking for updates
	static let checkForUpdatesActionItem = NSToolbarItem.Identifier("latest.checkForUpdatesActionItem")
	
	/// Action for updating all apps.
	static let updateAllActionItem = NSToolbarItem.Identifier("latest.updateAllActionItem")

	/// The visible count next to the update-all action.
	static let updateCountItem = NSToolbarItem.Identifier("latest.updateCountItem")
}
