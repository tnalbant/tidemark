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

		// Opened by macOS at login: the menu bar item is enough until the user asks for more.
		if Self.wasOpenedAtLogin, AutomationSettings.showInMenuBar { mainWindowController?.window?.close() }

		// Remove leftovers and expired backups of earlier runs.
		DispatchQueue.global(qos: .utility).async { AppBackupStore.shared.prune(removeAllStaging: true) }
    }

	/// Whether macOS opened the app as a login item. Only known while the app launches.
	private static var wasOpenedAtLogin: Bool {
		guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEOpenApplication) else { return false }
		return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
	}

	/// Quitting in the middle of an update could leave an app half replaced, so it is only done when the user insists.
	@MainActor private lazy var quitGuard = QuitGuard()

	func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
		return self.quitGuard.allowsQuitting() ? .terminateNow : .terminateCancel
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


/// Decides whether Tidemark may quit while updates run.
@MainActor
final class QuitGuard {

	enum Choice {
		/// Quit once the running updates ended.
		case whenDone
		/// Quit now, whatever happens to the updates.
		case now
		case cancel
	}

	private let runningUpdates: () -> Int
	private let ask: (Int) -> Choice
	private let quit: () -> Void
	private let interval: TimeInterval

	/// Whether the user already said to quit now.
	private var quitsNow = false
	private var waitsForUpdates = false

	init(
		runningUpdates: @escaping () -> Int = { UpdateQueue.shared.operationCount },
		ask: @escaping (Int) -> Choice = QuitGuard.askUser(runningUpdates:),
		quit: @escaping () -> Void = { NSApp.terminate(nil) },
		interval: TimeInterval = 1
	) {
		self.runningUpdates = runningUpdates
		self.ask = ask
		self.quit = quit
		self.interval = interval
	}

	/// Whether the app may quit right now. Otherwise it stays open, and quits by itself later if the user chose that.
	func allowsQuitting() -> Bool {
		let count = self.runningUpdates()
		guard count > 0, !self.quitsNow else { return true }

		switch self.ask(count) {
		case .now:
			self.quitsNow = true
			return true
		case .cancel:
			self.waitsForUpdates = false
			return false
		case .whenDone:
			guard !self.waitsForUpdates else { return false }
			self.waitsForUpdates = true
			SelfUpdater.whenIdle(isBusy: { self.waitsForUpdates && self.runningUpdates() > 0 }, interval: self.interval) {
				guard self.waitsForUpdates else { return }
				self.waitsForUpdates = false
				self.quit()
			}
			return false
		}
	}

	static func askUser(runningUpdates count: Int) -> Choice {
		let alert = NSAlert()
		alert.messageText = count == 1
			? NSLocalizedString("QuitDuringUpdateTitle", value: "An update is still running", comment: "Title of the alert shown when the user quits Tidemark while one update runs.")
			: String(format: NSLocalizedString("QuitDuringUpdatesTitle", value: "%d updates are still running", comment: "Title of the alert shown when the user quits Tidemark while several updates run. The placeholder is their number."), count)
		alert.informativeText = NSLocalizedString("QuitDuringUpdateMessage", value: "Quitting now can leave an app half updated. Tidemark can quit by itself when the updates are done.", comment: "Message of the alert shown when the user quits Tidemark while updates run.")
		alert.addButton(withTitle: NSLocalizedString("QuitWhenDoneAction", value: "Quit When Done", comment: "Button that quits Tidemark once the running updates ended."))
		alert.addButton(withTitle: NSLocalizedString("CancelAction", comment: "Cancel button in an update dialogue"))
		alert.addButton(withTitle: NSLocalizedString("QuitNowAction", value: "Quit Now", comment: "Button that quits Tidemark although updates are running.")).hasDestructiveAction = true
		NSApp.activate(ignoringOtherApps: true)
		switch alert.runModal() {
		case .alertFirstButtonReturn: return .whenDone
		case .alertThirdButtonReturn: return .now
		default: return .cancel
		}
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
