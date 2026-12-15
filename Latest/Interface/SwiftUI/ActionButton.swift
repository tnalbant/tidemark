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
		let releaseNotesCacheKey: String

		init(_ app: App) {
			self.identifier = app.identifier
			self.updateAvailable = app.updateAvailable
			self.releaseNotesCacheKey = app.releaseNotesCacheKey
		}
	}

	private var state: AppActionState {
		self.model?.state ?? .make(UpdateQueue.shared.displayState(for: self.app.identifier), updateAvailable: self.app.updateAvailable)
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
		case .update:
			self.capsule(NSLocalizedString("UpdateAction", comment: "Action to update a given app."))
				.help(self.externalHint)
		case .open:
			self.capsule(NSLocalizedString("OpenAction", comment: "Action to open a given app."))
		case .progress(let fraction, let status):
			let hint = NSLocalizedString("CancelUpdateHint", value: "Click to cancel the update", comment: "Tooltip hint and accessibility help on the progress button of a running update.")
			Button { self.model?.perform(self.app) } label: {
				ZStack {
					ProgressRing(fraction: fraction)
					Image(systemName: "stop.fill").font(.system(size: 8))
				}
				.frame(width: self.prominent ? 30 : 22, height: self.prominent ? 30 : 22)
				.contentShape(.circle)
			}
			.buttonStyle(.plain)
			.foregroundStyle(Color(nsColor: Theme.Color.accentText))
			.help(status + "\n" + hint)
			.accessibilityLabel(NSLocalizedString("CancelUpdateAccessibilityLabel", value: "Cancel update", comment: "Accessibility label of the progress button of a running update. Clicking it cancels the update."))
			.accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
			.accessibilityHint(hint)
		case .indeterminate(let status):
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
