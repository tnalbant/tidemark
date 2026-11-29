//
//  SettingsWindowManager.swift
//  Latest
//

import AppKit

/// Owns the single Settings window and opens it from anywhere in the app.
final class SettingsWindowManager {

	static let shared = SettingsWindowManager()

	private var windowController: NSWindowController?

	func show() {
		if windowController == nil {
			let storyboard = NSStoryboard(name: "Main", bundle: nil)
			windowController = storyboard.instantiateController(withIdentifier: "SettingsWindowController") as? NSWindowController
		}

		guard let windowController else { return }
		windowController.showWindow(nil)
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
			if let tabController = self?.windowController?.contentViewController as? SettingsTabViewController {
				tabController.applySharedContentSize()
			} else {
				self?.windowController?.window?.setContentSize(NSSize(width: 440, height: 400))
			}
		}
		windowController.window?.makeKeyAndOrderFront(nil)
		NSApp.activate(ignoringOtherApps: true)
	}

}