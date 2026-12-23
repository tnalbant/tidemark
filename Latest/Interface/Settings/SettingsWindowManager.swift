//
//  SettingsWindowManager.swift
//  Latest
//

import AppKit
import SwiftUI

/// Owns the single settings window with its SwiftUI tabs.
final class SettingsWindowManager {
	static let shared = SettingsWindowManager()

	/// The tabs in their order.
	enum Tab: Int {
		case general, automation, notifications, hidden, locations
	}

	private static let contentSize = NSSize(width: 500, height: 520)
	private var windowController: NSWindowController?

	@MainActor
	static func makeTabController() -> NSTabViewController {
		let tabs = NSTabViewController()
		tabs.tabStyle = .toolbar
		func add(_ view: some View, label: String, symbol: String) {
			let controller = NSHostingController(rootView: view.tint(Color(nsColor: Theme.Color.accent)).frame(width: contentSize.width, height: contentSize.height))
			controller.title = label
			controller.preferredContentSize = contentSize
			let item = NSTabViewItem(viewController: controller)
			item.label = label
			item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
			tabs.addTabViewItem(item)
		}
		add(GeneralSettingsView(), label: SettingsStrings.table("JNL-bS-gzr.title", "General"), symbol: "gearshape")
		add(AutomationSettingsView(), label: NSLocalizedString("AutomationSettingsTab", value: "Automation", comment: "Settings tab title for background checks and the menu bar item."), symbol: "clock")
		add(NotificationSettingsView(), label: NSLocalizedString("NotificationsSettingsTab", value: "Notifications", comment: "Settings tab title for notifications, quiet hours and the weekly summary."), symbol: "bell")
		add(HiddenAppsSettingsView(), label: NSLocalizedString("HiddenSettingsTab", value: "Hidden", comment: "Settings tab title for skipped versions, snoozed updates and ignored apps."), symbol: "eye.slash")
		add(LocationsSettingsView(), label: SettingsStrings.table("MRG-cS-c2g.title", "Locations"), symbol: "folder")
		return tabs
	}

	/// Called from menu actions, which always arrive on the main thread.
	func show(_ tab: Tab? = nil) {
		MainActor.assumeIsolated { self.present(tab) }
	}

	@MainActor
	private func present(_ tab: Tab?) {
		if self.windowController == nil {
			let window = NSWindow(contentViewController: Self.makeTabController())
			window.styleMask = [.titled, .closable]
			window.toolbarStyle = .preference
			window.isReleasedWhenClosed = false
			window.setContentSize(Self.contentSize)
			window.center()
			self.windowController = NSWindowController(window: window)
		}
		if let tab, let tabs = self.windowController?.contentViewController as? NSTabViewController {
			tabs.selectedTabViewItemIndex = tab.rawValue
		}
		self.windowController?.showWindow(nil)
		self.windowController?.window?.makeKeyAndOrderFront(nil)
		NSApp.activate(ignoringOtherApps: true)
	}
}
