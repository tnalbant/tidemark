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
	case indeterminate(status: String)
	case failed(Error)

	static func make(_ progress: UpdateOperation.ProgressState, updateAvailable: Bool) -> AppActionState {
		switch progress {
		case .none:
			return updateAvailable ? .update : .open
		case .pending:
			return .indeterminate(status: NSLocalizedString("WaitingUpdateStatus", comment: "Update progress state of waiting to start an update"))
		case .initializing:
			return .indeterminate(status: NSLocalizedString("InitializingUpdateStatus", comment: "Update progress state of initializing an update"))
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
			return .indeterminate(status: NSLocalizedString("InstallingUpdateStatus", comment: "Update progress state of installing an update"))
		case .error(let error):
			// With nothing left to update, an earlier failure no longer matters.
			return updateAvailable ? .failed(error) : .open
		case .cancelling:
			return .indeterminate(status: NSLocalizedString("CancellingUpdateStatus", comment: "Update progress state of cancelling an update"))
		}
	}
}

/// Follows the update queue for one app.
@MainActor @Observable
final class AppActionModel {
	private(set) var state: AppActionState

	@ObservationIgnored private var app: App
	@ObservationIgnored private var progress: UpdateOperation.ProgressState = .none
	/// The key under which the queue holds the handler. The queue retains its keys, so the model does not use itself.
	@ObservationIgnored private let token = NSObject()
	@ObservationIgnored private var isAttached = false

	init(app: App) {
		self.app = app
		self.state = .make(.none, updateAvailable: app.updateAvailable)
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
		self.state = .make(self.progress, updateAvailable: app.updateAvailable)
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
				self.state = .make(progress, updateAvailable: self.app.updateAvailable)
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
			self.app.performUpdate()
		case .open:
			self.app.open()
		case .progress:
			self.app.cancelUpdate()
		case .indeterminate, .failed:
			break
		}
	}

	func retry(_ latest: App) {
		self.refresh(app: latest)
		self.app.performUpdate()
	}
}
