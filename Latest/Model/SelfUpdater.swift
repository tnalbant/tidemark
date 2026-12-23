//
//  SelfUpdater.swift
//  Latest
//

import AppKit
import Sparkle

/// Updates Tidemark itself, with Sparkle's own windows.
///
/// Tidemark is left out of its own app list: installing an update quits the app, so the update cannot run in the
/// queue next to the updates of other apps.
@MainActor
final class SelfUpdater: NSObject {

	static let shared = SelfUpdater()

	/// Whether this build knows where its updates come from and which key signs them. Without the key nothing could be
	/// verified, so the updater stays off and hidden.
	nonisolated static func isConfigured(info: [String: Any]?, isRunningTests: Bool = AutoInstaller.isRunningTests) -> Bool {
		guard !isRunningTests, let info else { return false }
		guard let feed = (info["SUFeedURL"] as? String).flatMap({ URL(string: $0) }), feed.scheme == "https" else { return false }
		// An Ed25519 public key has 32 bytes.
		guard let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32 else { return false }
		return true
	}

	/// Whether Tidemark can update itself.
	let isAvailable = SelfUpdater.isConfigured(info: Bundle.main.infoDictionary)

	private var controller: SPUStandardUpdaterController?

	/// Starts looking for updates of Tidemark, at most once a day and only if the user did not turn it off.
	func start() {
		guard self.isAvailable, self.controller == nil else { return }
		self.controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
		self.addMenuItem()
	}

	/// Checks now and shows the result, whatever it is.
	@objc func checkForUpdates() {
		NSApp.activate(ignoringOtherApps: true)
		self.controller?.checkForUpdates(nil)
	}

	/// Whether Tidemark looks for its own updates by itself.
	var checksAutomatically: Bool {
		get { self.controller?.updater.automaticallyChecksForUpdates ?? false }
		set { self.controller?.updater.automaticallyChecksForUpdates = newValue }
	}

	static var menuTitle: String {
		NSLocalizedString("SelfUpdateMenuItem", value: "Check for Tidemark Updates…", comment: "Item of the app menu that checks for a new version of Tidemark itself.")
	}

	/// Adds the command below "About Tidemark", where macOS apps have it.
	private func addMenuItem() {
		guard let menu = NSApp.mainMenu?.items.first?.submenu else { return }
		let item = NSMenuItem(title: Self.menuTitle, action: #selector(self.checkForUpdates), keyEquivalent: "")
		item.target = self
		menu.insertItem(item, at: min(1, menu.numberOfItems))
	}


	// MARK: - Waiting for running updates

	/// Calls `action` as soon as `isBusy` says no, looking again after every interval.
	static func whenIdle(isBusy: @escaping @MainActor () -> Bool, interval: TimeInterval = 1, action: @escaping @MainActor () -> Void) {
		guard isBusy() else { return action() }
		DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
			MainActor.assumeIsolated { self.whenIdle(isBusy: isBusy, interval: interval, action: action) }
		}
	}
}

extension SelfUpdater: SPUUpdaterDelegate {

	/// Quitting in the middle of another app's update could leave that app half replaced, so the relaunch waits.
	nonisolated func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
		MainActor.assumeIsolated {
			let isBusy = { @MainActor in UpdateQueue.shared.operationCount > 0 }
			guard isBusy() else { return false }
			Self.whenIdle(isBusy: isBusy, action: installHandler)
			return true
		}
	}
}
