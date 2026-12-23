//
//  AppActionModel.swift
//  Latest
//

import AppKit
import Observation

/// What the action button of an app currently offers or reports.
enum AppActionState {
	case update
	case open
	case progress(fraction: Double, status: String)
	case indeterminate(status: String, canCancel: Bool)
	/// The update starts once the user quit the app.
	case waitingForQuit
	case failed(Error)

	/// What the state says about a running update. `nil` while none runs.
	var status: String? {
		switch self {
		case .progress(_, let status), .indeterminate(let status, _): status
		case .waitingForQuit: NSLocalizedString("WaitingForQuitStatus", value: "Updates when you quit it", comment: "Status of an app whose update starts once the user quits the app. Keep it short.")
		case .update, .open, .failed: nil
		}
	}

	static func make(_ progress: UpdateOperation.ProgressState, updateAvailable: Bool) -> AppActionState {
		switch progress {
		case .none:
			return updateAvailable ? .update : .open
		case .pending:
			return .indeterminate(status: NSLocalizedString("WaitingUpdateStatus", comment: "Update progress state of waiting to start an update"), canCancel: progress.isCancellable)
		case .initializing:
			return .indeterminate(status: NSLocalizedString("InitializingUpdateStatus", comment: "Update progress state of initializing an update"), canCancel: progress.isCancellable)
		case .downloading(0, 0):
			return .indeterminate(status: NSLocalizedString("DownloadingUnknownSizeStatus", value: "Downloading", comment: "Update progress state of downloading an update whose size is not known"), canCancel: progress.isCancellable)
		case .downloading(let loadedSize, let totalSize):
			// Downloading fills three quarters of the ring, extracting the rest.
			let fraction = totalSize > 0 ? Double(loadedSize) / Double(totalSize) : 0
			let formatter = ByteCountFormatter()
			formatter.countStyle = .file
			let format = NSLocalizedString("DownloadingUpdateStatus", comment: "Update progress state of downloading an update. The first %@ stands for the already downloaded bytes, the second one for the total amount of bytes. One expected output would be 'Downloading 3 MB of 21 MB'")
			let status = String.localizedStringWithFormat(format, formatter.string(fromByteCount: loadedSize), formatter.string(fromByteCount: totalSize))
			return .progress(fraction: min(max(fraction, 0), 1) * 0.75, status: status)
		case .extracting(let progress):
			return .progress(fraction: 0.75 + progress * 0.25, status: NSLocalizedString("ExtractingUpdateStatus", comment: "Update progress state of extracting the downloaded update"))
		case .installing:
			return .indeterminate(status: NSLocalizedString("InstallingUpdateStatus", comment: "Update progress state of installing an update"), canCancel: progress.isCancellable)
		case .error(let error):
			// With nothing left to update, an earlier failure no longer matters.
			return updateAvailable ? .failed(error) : .open
		case .cancelling:
			return .indeterminate(status: NSLocalizedString("CancellingUpdateStatus", comment: "Update progress state of cancelling an update"), canCancel: progress.isCancellable)
		}
	}
}

/// Follows the update queue for one app.
@MainActor @Observable
final class AppActionModel {
	/// What the queue says about the app. `state` adds whether its update waits for the app to quit.
	private var queueState: AppActionState

	var state: AppActionState {
		self.starter.isWaiting(self.identifier) ? .waitingForQuit : self.queueState
	}

	private var identifier: App.Bundle.Identifier
	@ObservationIgnored private let starter: UpdateStarter
	@ObservationIgnored private var app: App
	@ObservationIgnored private var progress: UpdateOperation.ProgressState = .none
	/// The key under which the queue holds the handler. The queue retains its keys, so the model does not use itself.
	@ObservationIgnored private let token = NSObject()
	@ObservationIgnored private var isAttached = false

	init(app: App, starter: UpdateStarter = .shared) {
		self.starter = starter
		self.app = app
		self.identifier = app.identifier
		self.queueState = .make(.none, updateAvailable: app.updateAvailable)
		self.attach()
	}

	/// Adopts newer information about the app, which may also be a different app.
	func refresh(app: App) {
		let isOtherApp = app.identifier != self.app.identifier
		if isOtherApp {
			self.detach()
			self.progress = .none
		}
		self.app = app
		if isOtherApp { self.identifier = app.identifier }
		self.queueState = .make(self.progress, updateAvailable: app.updateAvailable)
		self.attach()
	}

	func attach() {
		guard !self.isAttached else { return }
		self.isAttached = true
		// The queue calls the handler right away with the current state, and later ones on the main queue.
		UpdateQueue.shared.addObserver(self.token, to: self.app.identifier) { [weak self] progress in
			MainActor.assumeIsolated {
				guard let self else { return }
				self.progress = progress
				self.queueState = .make(progress, updateAvailable: self.app.updateAvailable)
			}
		}
	}

	func detach() {
		guard self.isAttached else { return }
		self.isAttached = false
		UpdateQueue.shared.removeObserver(self.token, for: self.app.identifier)
	}

	/// Performs what the button currently offers, on the newest information about the app.
	/// Failures are presented by the view.
	func perform(_ latest: App) {
		self.refresh(app: latest)
		switch self.state {
		case .update:
			// The question about an open app must not run inside the click that asked for the update.
			DispatchQueue.main.async { self.starter.update(self.app) }
		case .open:
			self.app.open()
		case .progress, .indeterminate(_, canCancel: true):
			UpdateQueue.shared.cancelUpdate(for: self.app.identifier)
		case .waitingForQuit:
			self.starter.cancelWaiting(self.app.identifier)
		case .indeterminate(_, canCancel: false), .failed:
			break
		}
	}

	func retry(_ latest: App) {
		self.refresh(app: latest)
		self.starter.update(self.app)
	}
}
