//
//  ActionButton.swift
//  Latest
//

import SwiftUI

/// The capsule offering to update or open an app, showing progress while an update runs.
struct ActionButton: View {
	let app: App
	let prominent: Bool

	/// What the button shows depends on, as values.
	///
	/// `App` is a class, and SwiftUI compares a class property by its address. A new snapshot of the app can
	/// land at the address of an earlier one, and the button would then keep showing the earlier state. These
	/// values make every change that matters visible to SwiftUI.
	private let inputs: Inputs

	@State private var model: AppActionModel?
	@State private var presentedError: Error?

	init(app: App, prominent: Bool) {
		self.app = app
		self.prominent = prominent
		self.inputs = Inputs(app)
	}

	/// The parts of an app the button depends on.
	struct Inputs: Equatable {
		let identifier: App.Bundle.Identifier
		let updateAvailable: Bool
		let usesBuiltInUpdater: Bool
		let releaseNotesCacheKey: String

		init(_ app: App) {
			self.identifier = app.identifier
			self.updateAvailable = app.updateAvailable
			self.usesBuiltInUpdater = app.usesBuiltInUpdater
			self.releaseNotesCacheKey = app.releaseNotesCacheKey
		}
	}

	private var state: AppActionState {
		if let model = self.model { return model.state }
		if UpdateStarter.shared.isWaiting(self.app.identifier) { return .waitingForQuit }
		return .make(UpdateQueue.shared.displayState(for: self.app.identifier), updateAvailable: self.app.updateAvailable)
	}

	var body: some View {
		self.content
			.onAppear { self.connect() }
			.onDisappear { self.model?.detach() }
			.onChange(of: self.inputs) { self.connect() }
			.alert(self.errorTitle, isPresented: Binding(get: { self.presentedError != nil }, set: { if !$0 { self.presentedError = nil } })) {
				Button(NSLocalizedString("RetryAction", comment: "Button to retry an update in an error dialogue")) { self.model?.retry(self.app) }
				Button(NSLocalizedString("CancelAction", comment: "Cancel button in an update dialogue"), role: .cancel) {}
			} message: {
				Text(self.presentedError?.localizedDescription ?? "")
			}
	}

	@ViewBuilder private var content: some View {
		switch self.state {
		case .update where !self.prominent && !self.app.usesBuiltInUpdater:
			self.linkButton
		case .update:
			self.capsule(self.app.shortUpdateTitle)
				.help(self.externalHint)
				.accessibilityLabel(self.app.updateTitle)
		case .open:
			self.capsule(NSLocalizedString("OpenAction", comment: "Action to open a given app."))
		case .progress(let fraction, let status):
			self.cancelButton(status: status, value: fraction.formatted(.percent.precision(.fractionLength(0)))) { ProgressRing(fraction: fraction) }
		case .indeterminate(let status, canCancel: true):
			self.cancelButton(status: status, value: status) { SpinningRing() }
		case .waitingForQuit:
			self.cancelButton(status: self.state.status ?? "", value: self.state.status ?? "") { Circle().stroke(style: StrokeStyle(lineWidth: 2, dash: [3, 3])) }
		case .indeterminate(let status, canCancel: false):
			ProgressView()
				.controlSize(.small)
				.help(status)
				.accessibilityLabel(status)
		case .failed(let error):
			Button { self.presentedError = error } label: {
				Image(systemName: "exclamationmark.triangle.fill")
					.foregroundStyle(.orange)
					.font(self.prominent ? .title2 : .body)
			}
			.buttonStyle(.plain)
			.accessibilityLabel(NSLocalizedString("ErrorButtonAccessibilityTitle", comment: "Description of button that opens an error dialogue."))
		}
	}

	/// A ring around a stop symbol, which cancels the update.
	private func cancelButton(status: String, value: String, @ViewBuilder ring: () -> some View) -> some View {
		let hint = NSLocalizedString("CancelUpdateHint", value: "Click to cancel the update", comment: "Tooltip hint and accessibility help on the progress button of a running update.")
		return Button { self.model?.perform(self.app) } label: {
			ZStack {
				ring()
				Image(systemName: "stop.fill").font(.system(size: 8))
			}
			.frame(width: self.prominent ? 30 : 22, height: self.prominent ? 30 : 22)
			.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.foregroundStyle(Color(nsColor: Theme.Color.accentText))
		.help(status + "\n" + hint)
		.accessibilityLabel(NSLocalizedString("CancelUpdateAccessibilityLabel", value: "Cancel update", comment: "Accessibility label of the progress button of a running update. Clicking it cancels the update."))
		.accessibilityValue(value)
		.accessibilityHint(hint)
	}

	/// Leads out of Tidemark to where the update is. The group of the list says where that is.
	private var linkButton: some View {
		Button { self.model?.perform(self.app) } label: {
			Image(systemName: "arrow.up.forward")
				.font(.system(size: 12, weight: .semibold))
				.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
				.frame(width: 28, height: 26)
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.help(self.externalHint)
		.accessibilityLabel(self.app.updateTitle)
	}

	@ViewBuilder private func capsule(_ title: String) -> some View {
		Button { self.model?.perform(self.app) } label: {
			Text(title)
				.font(.system(size: self.prominent ? 14 : 12, weight: .bold))
				.lineLimit(1)
				.foregroundStyle(Color(nsColor: self.prominent ? Theme.Color.onAccent : Theme.Color.accentText))
				.padding(.horizontal, self.prominent ? 26 : 12)
				.padding(.vertical, self.prominent ? 8 : 4)
				.background(Color(nsColor: self.prominent ? Theme.Color.accent : Theme.Color.raisedSurface), in: .capsule)
				.contentShape(.capsule)
		}
		.buttonStyle(.plain)
		.fixedSize()
	}

	private var externalHint: String {
		guard let updater = self.app.externalUpdaterName else { return "" }
		return String(format: NSLocalizedString("ExternalUpdateAction", comment: "Action to update a given app outside of Latest. The placeholder is filled with the name of the external updater. (App Store, App Name)"), updater)
	}

	private var errorTitle: String {
		String.localizedStringWithFormat(NSLocalizedString("UpdateErrorAlertTitle", comment: "Title of alert stating that an error occurred during an app update. The placeholder %@ will be replaced with the name of the app."), self.app.name)
	}

	private func connect() {
		if let model = self.model {
			model.refresh(app: self.app)
		} else {
			self.model = AppActionModel(app: self.app)
		}
	}
}

/// A quarter ring that turns while the progress is unknown. It stands still if the user reduced motion.
private struct SpinningRing: View {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		TimelineView(.animation(minimumInterval: 1 / 30, paused: self.reduceMotion)) { context in
			ZStack {
				Circle().stroke(Color(nsColor: Theme.Color.accentSoft), lineWidth: 2.5)
				Circle().trim(from: 0, to: 0.25)
					.stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
					.rotationEffect(.degrees(self.reduceMotion ? -90 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
			}
		}
	}
}

/// The second line of a row: what a running update does, or else the usual text.
struct UpdateStatusLine<Idle: View>: View {
	let app: App
	@ViewBuilder let idle: Idle
	@State private var model: AppActionModel?

	var body: some View {
		Group {
			if let status = self.model?.state.status {
				Text(status).monospacedDigit().lineLimit(1).truncationMode(.middle).help(status)
			} else {
				self.idle
			}
		}
		.onAppear {
			if let model = self.model { model.refresh(app: self.app) } else { self.model = AppActionModel(app: self.app) }
		}
		.onDisappear { self.model?.detach() }
		.onChange(of: ActionButton.Inputs(self.app)) { self.model?.refresh(app: self.app) }
	}
}

private struct ProgressRing: View {
	let fraction: Double

	var body: some View {
		ZStack {
			Circle().stroke(Color(nsColor: Theme.Color.accentSoft), lineWidth: 2.5)
			Circle().trim(from: 0, to: self.fraction)
				.stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
				.rotationEffect(.degrees(-90))
		}
	}
}
