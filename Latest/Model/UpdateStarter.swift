//
//  UpdateStarter.swift
//  Latest
//

import AppKit
import Observation

/// Starts the updates the user asked for, and asks first when an app would have to quit for it.
///
/// Every update the user starts goes through here, so an open app is treated the same whatever updates it. Automatic
/// updates do not: they leave open apps alone.
@MainActor @Observable
final class UpdateStarter {

	static let shared = UpdateStarter()

	/// What to do about the apps that are open.
	enum Choice {
		/// Quit them, update them and open them again.
		case quitApps
		/// Update them once the user quit them.
		case whenQuit
		/// Update nothing.
		case cancel
	}

	private struct Waiting {
		let app: App
		/// Whether Tidemark quit the app and has to open it again.
		let reopens: Bool
	}

	/// The apps whose update starts once they quit.
	private var waiting = [App.Bundle.Identifier: Waiting]()

	@ObservationIgnored private let isRunning: (App) -> Bool
	@ObservationIgnored private let ask: ([App], _ alsoUpdatesClosedApps: Bool) -> Choice
	@ObservationIgnored private let quit: (App) -> Void
	@ObservationIgnored private let start: (App) -> Void
	@ObservationIgnored private let reopen: (App) -> Void
	@ObservationIgnored private let queue: UpdateQueue
	@ObservationIgnored private var observer: NSObjectProtocol?
	@ObservationIgnored private var reopenTokens = [App.Bundle.Identifier: NSObject]()

	init(
		isRunning: @escaping (App) -> Bool = AutoInstaller.isApplicationRunning(_:),
		ask: @escaping ([App], Bool) -> Choice = UpdateStarter.askUser(about:alsoUpdatesClosedApps:),
		quit: @escaping (App) -> Void = UpdateStarter.quitApp(_:),
		start: @escaping (App) -> Void = { $0.performUpdate() },
		reopen: @escaping (App) -> Void = UpdateStarter.reopenApp(_:),
		queue: UpdateQueue = .shared
	) {
		self.isRunning = isRunning
		self.ask = ask
		self.quit = quit
		self.start = start
		self.reopen = reopen
		self.queue = queue
		self.observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.startWaitingApps() }
		}
	}

	deinit {
		if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
	}


	// MARK: - Starting

	/// Updates one app. An app Tidemark cannot update itself is handed to whatever does, e.g. the App Store.
	func update(_ app: App) {
		guard app.usesBuiltInUpdater else { return app.performUpdate() }
		self.update([app])
	}

	/// Updates the apps Tidemark can update itself.
	func update(_ apps: [App]) {
		let apps = apps.filter { $0.usesBuiltInUpdater && !$0.isUpdating && !self.isWaiting($0.identifier) }
		let open = apps.filter(self.isRunning)
		let closed = apps.filter { app in !open.contains { $0.identifier == app.identifier } }

		if !open.isEmpty {
			let choice = self.ask(open, !closed.isEmpty)
			guard choice != .cancel else { return }
			for app in open {
				self.waiting[app.identifier] = Waiting(app: app, reopens: choice == .quitApps)
			}
			if choice == .quitApps { open.forEach(self.quit) }
		}
		closed.forEach(self.start)
		// An app may have quit while the question was on screen.
		self.startWaitingApps()
	}

	/// Starts the updates of the waiting apps that are not open any more.
	func startWaitingApps() {
		for (identifier, entry) in self.waiting where !self.isRunning(entry.app) {
			self.waiting[identifier] = nil
			self.start(entry.app)
			if entry.reopens { self.reopenAfterUpdate(entry.app) }
		}
	}


	// MARK: - Waiting

	/// Whether the update of the app starts once it quits.
	func isWaiting(_ identifier: App.Bundle.Identifier) -> Bool {
		self.waiting[identifier] != nil
	}

	var waitingCount: Int { self.waiting.count }

	func cancelWaiting(_ identifier: App.Bundle.Identifier) {
		self.waiting[identifier] = nil
	}

	func cancelAllWaiting() {
		self.waiting.removeAll()
	}


	// MARK: - Opening again

	/// Opens the app once its update ended, however it ended.
	private func reopenAfterUpdate(_ app: App) {
		guard self.queue.contains(app.identifier) else { return self.reopen(app) }
		let token = NSObject()
		self.reopenTokens[app.identifier] = token
		self.queue.addObserver(token, to: app.identifier) { [weak self] progress in
			MainActor.assumeIsolated {
				switch progress {
				case .none, .error:
					guard let self, self.reopenTokens.removeValue(forKey: app.identifier) != nil else { return }
					self.queue.removeObserver(token, for: app.identifier)
					self.reopen(app)
				default:
					break
				}
			}
		}
	}


	// MARK: - Defaults

	/// Asks the app to quit, as the user would. The app can still ask about unsaved changes, or refuse.
	static func quitApp(_ app: App) {
		let target = app.fileURL.standardizedFileURL
		for running in NSWorkspace.shared.runningApplications where running.bundleURL?.standardizedFileURL == target {
			running.terminate()
		}
	}

	static func reopenApp(_ app: App) {
		let configuration = NSWorkspace.OpenConfiguration()
		configuration.activates = false
		NSWorkspace.shared.openApplication(at: app.fileURL, configuration: configuration)
	}

	static func askUser(about apps: [App], alsoUpdatesClosedApps: Bool) -> Choice {
		let alert = NSAlert()
		if apps.count == 1 {
			alert.messageText = String(format: NSLocalizedString("QuitToUpdateTitle", value: "%@ is open", comment: "Title of the alert shown when an app has to quit before it is updated. The placeholder is the app name."), apps[0].name)
		} else {
			alert.messageText = String(format: NSLocalizedString("QuitToUpdateTitleSeveral", value: "%d apps are open", comment: "Title of the alert shown when several apps have to quit before they are updated. The placeholder is the number of apps."), apps.count)
		}
		var text = [String]()
		if apps.count > 1 { text.append(ListFormatter.localizedString(byJoining: apps.map(\.name)) + ".") }
		text.append(NSLocalizedString("QuitToUpdateMessage", value: "To be updated it has to quit. Tidemark opens it again afterwards. An app with unsaved changes asks you first.", comment: "Message of the alert shown when apps have to quit before they are updated."))
		if alsoUpdatesClosedApps {
			text.append(NSLocalizedString("QuitToUpdateOthers", value: "The other apps are updated right away.", comment: "Added to the message of the alert when some of the apps to update are not open."))
		}
		alert.informativeText = text.joined(separator: " ")
		alert.addButton(withTitle: NSLocalizedString("QuitAndUpdateAction", value: "Quit and Update", comment: "Button that quits the open apps and updates them."))
		alert.addButton(withTitle: NSLocalizedString("UpdateWhenQuitAction", value: "Update When I Quit", comment: "Button that updates the open apps as soon as the user quits them."))
		alert.addButton(withTitle: NSLocalizedString("CancelAction", comment: "Cancel button in an update dialogue"))
		switch alert.runModal() {
		case .alertFirstButtonReturn: return .quitApps
		case .alertSecondButtonReturn: return .whenQuit
		default: return .cancel
		}
	}
}
