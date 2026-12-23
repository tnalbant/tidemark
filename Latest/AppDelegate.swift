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

	/// Warns about updates that were not installed because of their signature.
	private var blockedUpdateAlerts: BlockedUpdateAlertPresenter?

    func applicationDidFinishLaunching(_ aNotification: Notification) {
		let mainWindowController = NSApp.windows
			.first(where: { $0.identifier?.rawValue == "MainWindow" })?
			.windowController as? MainWindowController

		AutomationController.shared.start(with: mainWindowController)
		SelfUpdater.shared.start()

		let alerts = BlockedUpdateAlertPresenter()
		alerts.start()
		self.blockedUpdateAlerts = alerts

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


/// Shows a critical alert for every update that was blocked because of its signature, one after another.
@MainActor
final class BlockedUpdateAlertPresenter {

	private var observer: NSObjectProtocol?
	private var queue: [UpdateBlockedNotice] = []
	private var isShowing = false

	/// Called with the alert to show. Tests replace it.
	var present: (NSAlert, @escaping () -> Void) -> Void = BlockedUpdateAlertPresenter.presentOnMainWindow

	func start() {
		// Tests post notifications of their own; a modal alert would block them.
		guard self.observer == nil, NSClassFromString("XCTestCase") == nil else { return }
		self.observer = NotificationCenter.default.addObserver(forName: .updateBlockedBySignature, object: nil, queue: .main) { [weak self] notification in
			guard let notice = notification.object as? UpdateBlockedNotice else { return }
			MainActor.assumeIsolated { self?.enqueue(notice) }
		}
	}

	func enqueue(_ notice: UpdateBlockedNotice) {
		self.queue.append(notice)
		self.showNext()
	}

	private func showNext() {
		guard !self.isShowing, !self.queue.isEmpty else { return }
		self.isShowing = true
		let notice = self.queue.removeFirst()
		let alert = NSAlert()
		alert.alertStyle = .critical
		alert.messageText = String(format: NSLocalizedString("UpdateBlockedTitle", value: "%@ was not updated", comment: "Title shown when an update was blocked because of its signature. The parameter is the app name."), notice.appName)
		alert.informativeText = notice.message
		alert.addButton(withTitle: NSLocalizedString("DoneAction", value: "Done", comment: "Button that closes the update history sheet."))
		self.present(alert) { [weak self] in
			self?.isShowing = false
			self?.showNext()
		}
	}

	/// A sheet on the main window if it is visible, otherwise a standalone alert.
	private static func presentOnMainWindow(_ alert: NSAlert, completion: @escaping () -> Void) {
		if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "MainWindow" }), window.isVisible, !window.isMiniaturized {
			alert.beginSheetModal(for: window) { _ in completion() }
		} else {
			NSApp.activate(ignoringOtherApps: true)
			alert.runModal()
			completion()
		}
	}

}
