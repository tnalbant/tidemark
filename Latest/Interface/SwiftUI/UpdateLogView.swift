//
//  UpdateLogView.swift
//  Latest
//

import SwiftUI
import Observation

/// The update log as shown in the history sheet. It reloads when the log changes.
@MainActor @Observable
final class UpdateLogModel {
	private(set) var entries: [UpdateLogEntry]

	@ObservationIgnored private let log: UpdateLog
	@ObservationIgnored private var observer: NSObjectProtocol?

	init(log: UpdateLog = .shared) {
		self.log = log
		self.entries = log.entries
		self.observer = NotificationCenter.default.addObserver(forName: .updateLogDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.reload() }
		}
	}

	deinit {
		if let observer { NotificationCenter.default.removeObserver(observer) }
	}

	func reload() {
		self.entries = self.log.entries
	}

	func clear() {
		self.log.clear()
		self.reload()
	}
}

/// The list of updates installed by Tidemark.
struct UpdateLogView: View {
	@State private var model = UpdateLogModel()
	@State private var confirmsClearing = false
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		VStack(spacing: 0) {
			Text(NSLocalizedString("UpdateHistoryTitle", value: "Update History", comment: "Title of the sheet listing the updates installed by the app."))
				.font(.headline)
				.padding(.top, 16)
				.padding(.bottom, 10)
				.accessibilityAddTraits(.isHeader)
			if self.model.entries.isEmpty {
				ContentUnavailableView(
					NSLocalizedString("UpdateHistoryEmpty", value: "No updates yet", comment: "Title shown when the update history is empty."),
					systemImage: "clock.arrow.circlepath",
					description: Text(NSLocalizedString("UpdateHistoryEmptyDescription", value: "Apps you update with Tidemark will appear here.", comment: "Description shown when the update history is empty."))
				)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				List(self.model.entries) { entry in
					self.row(entry)
				}
				.listStyle(.inset)
			}
			Divider()
			HStack {
				Button(NSLocalizedString("ClearUpdateHistoryAction", value: "Clear History", comment: "Button that removes all entries of the update history.")) {
					self.confirmsClearing = true
				}
				.disabled(self.model.entries.isEmpty)
				.confirmationDialog(
					NSLocalizedString("ClearUpdateHistoryConfirm", value: "Clear the update history?", comment: "Title of the confirmation before the update history is cleared."),
					isPresented: self.$confirmsClearing
				) {
					Button(NSLocalizedString("ClearUpdateHistoryAction", value: "Clear History", comment: "Button that removes all entries of the update history."), role: .destructive) {
						self.model.clear()
					}
				}
				Spacer()
				Button(NSLocalizedString("DoneAction", value: "Done", comment: "Button that closes the update history sheet.")) { self.dismiss() }
					.keyboardShortcut(.defaultAction)
			}
			.padding(12)
		}
		.frame(minWidth: 400, idealWidth: 460, minHeight: 340, idealHeight: 420)
	}

	private func row(_ entry: UpdateLogEntry) -> some View {
		HStack(alignment: .firstTextBaseline) {
			VStack(alignment: .leading, spacing: 2) {
				Text(entry.appName).fontWeight(.semibold)
				Text(entry.compactVersions)
					.font(.subheadline)
					.monospacedDigit()
					.foregroundStyle(.secondary)
			}
			Spacer(minLength: 8)
			VStack(alignment: .trailing, spacing: 2) {
				Text(entry.method.title)
				Text(entry.date.formatted(date: .abbreviated, time: .shortened))
			}
			.font(.subheadline)
			.foregroundStyle(.secondary)
		}
		.padding(.vertical, 2)
		.accessibilityElement(children: .combine)
	}
}
