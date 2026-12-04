//
//  AppDelegate.swift
//  Latest
//
//  Created by Max Langer on 15.02.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import Cocoa

@NSApplicationMain
class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ aNotification: Notification) {
		let mainWindowController = NSApp.windows
			.first(where: { $0.identifier?.rawValue == "MainWindow" })?
			.windowController as? MainWindowController

		AutomationController.shared.start(with: mainWindowController)

		// Remove leftovers and expired backups of earlier runs.
		DispatchQueue.global(qos: .utility).async { AppBackupStore.shared.prune(removeAllStaging: true) }
    }

    func applicationWillTerminate(_ aNotification: Notification) {
        // Insert code here to tear down your application
    }
	
	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
		// Keep running in the menu bar when the user enabled it.
		return !AutomationSettings.showInMenuBar
	}

	func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
		if !flag {
			AutomationController.shared.showMainWindow()
		}
		return true
	}
    
	@IBAction func showSettings(_ sender: Any?) {
		SettingsWindowManager.shared.show()
	}

	/// Tidemark has no Help Book, so the Help menu opens the README instead of an empty help window.
	@IBAction func openHelp(_ sender: Any?) {
		NSWorkspace.shared.open(URL(string: "https://github.com/tnalbant/tidemark#readme")!)
	}

}
