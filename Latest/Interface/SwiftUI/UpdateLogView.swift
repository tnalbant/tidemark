//
//  UpdateLogView.swift
//  Latest
//

import SwiftUI
import AppKit
import Observation

/// The update log as shown in the history sheet. It reloads when the log changes.
@MainActor @Observable
final class UpdateLogModel {
	private(set) var entries: [UpdateLogEntry]

	/// Bumped when backups change, so views asking `canUndo` update.
	private(set) var backupRevision = 0

	@ObservationIgnored private let log: UpdateLog
	@ObservationIgnored private let backupStore: AppBackupStore
	@ObservationIgnored private let isRunning: @Sendable (URL) -> Bool
	@ObservationIgnored private var observers: [NSObjectProtocol] = []

	init(log: UpdateLog = .shared, backupStore: AppBackupStore = .shared, isRunning: @escaping @Sendable (URL) -> Bool = UpdateLogModel.isApplicationRunning(at:)) {
		self.log = log
		self.backupStore = backupStore
		self.isRunning = isRunning
		self.entries = log.entries
		self.observers.append(NotificationCenter.default.addObserver(forName: .updateLogDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.reload() }
		})
		self.observers.append(NotificationCenter.default.addObserver(forName: .appBackupsDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.backupRevision += 1 }
		})
	}

	deinit {
		for observer in self.observers { NotificationCenter.default.removeObserver(observer) }
	}

	func reload() {
		self.entries = self.log.entries
	}

	/// Whether an app at the location is running.
	nonisolated static func isApplicationRunning(at url: URL) -> Bool {
		let target = url.standardizedFileURL
		return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == target }
	}

	/// The last update of each app that is still installed, newest first. An update that was undone is left out.
	func recentInstalls(limit: Int) -> [UpdateLogEntry] {
		var seen = Set<String>()
		var recent = [UpdateLogEntry]()
		// The other outcomes left the app as it was.
		for entry in self.entries where entry.outcome == nil || entry.outcome == .restored {
			guard recent.count < limit else { break }
			if seen.insert(entry.bundleIdentifier).inserted && entry.outcome == nil { recent.append(entry) }
		}
		return recent
	}

	// MARK: - Undo

	/// The backup that restores the version before the entry's update.
	func backup(for entry: UpdateLogEntry) -> AppBackup? {
		guard let id = entry.backupID else { return nil }
		return self.backupStore.backup(id: id)
	}

	/// Whether the update can be undone: only the newest entry of an app, not yet undone, with a backup that still exists.
	func canUndo(_ entry: UpdateLogEntry) -> Bool {
		_ = self.backupRevision
		guard entry.outcome == nil, entry.backupID != nil, self.backup(for: entry) != nil else { return false }
		return self.entries.first { $0.bundleIdentifier == entry.bundleIdentifier }?.id == entry.id
	}

	/// Whether the app of the entry is running.
	func isRunning(_ entry: UpdateLogEntry) -> Bool {
		self.isRunning(URL(fileURLWithPath: entry.appPath, isDirectory: true))
	}

	/// The version installed now, for the confirmation.
	func installedVersionText(for entry: UpdateLogEntry) -> String {
		guard let info = UpdateLog.readInstalledInfo(at: URL(fileURLWithPath: entry.appPath, isDirectory: true)) else { return entry.toVersion }
		return UpdateLog.versionString(info.version)
	}

	/// The version the backup restores.
	func backupVersionText(for entry: UpdateLogEntry) -> String {
		self.backup(for: entry).map { UpdateLog.versionString($0.version) } ?? entry.fromVersion
	}

	/// Asks the app to quit and waits for it, without blocking. Returns whether it quit.
	func quit(_ entry: UpdateLogEntry, timeout: TimeInterval = 15, pollInterval: TimeInterval = 0.5) async -> Bool {
		let target = URL(fileURLWithPath: entry.appPath, isDirectory: true).standardizedFileURL
		for application in NSWorkspace.shared.runningApplications where application.bundleURL?.standardizedFileURL == target {
			application.terminate()
		}
		let deadline = Date().addingTimeInterval(timeout)
		while self.isRunning(entry) {
			if Date() >= deadline { return false }
			try? await Task.sleep(for: .seconds(pollInterval))
		}
		return true
	}

	/// Restores the backup of the entry and logs it. The file work happens off the main thread.
	func restore(_ entry: UpdateLogEntry, trash: (@Sendable (URL) throws -> URL)? = nil) async throws {
		guard let id = entry.backupID else { throw AppBackupError.missingBackup }
		let store = self.backupStore, isRunning = self.isRunning
		let result: AppBackupStore.RestoreResult = try await withCheckedThrowingContinuation { continuation in
			DispatchQueue.global(qos: .userInitiated).async {
				do {
					if let trash {
						continuation.resume(returning: try store.restore(id: id, isRunning: isRunning, trash: trash))
					} else {
						continuation.resume(returning: try store.restore(id: id, isRunning: isRunning))
					}
				} catch {
					continuation.resume(throwing: error)
				}
			}
		}
		let versions: (from: String, to: String)
		if let replaced = result.replacedVersion {
			versions = UpdateLog.versionStrings(from: replaced, to: result.restored.version)
		} else {
			versions = (entry.toVersion, UpdateLog.versionString(result.restored.version))
		}
		self.log.append(UpdateLogEntry(
			id: UUID(), date: Date(), appName: result.restored.name, bundleIdentifier: entry.bundleIdentifier, appPath: entry.appPath,
			fromVersion: versions.from, toVersion: versions.to, method: entry.method, outcome: .restored
		))
		self.reload()
		NotificationCenter.default.post(name: .updateOperationDidFinish, object: URL(fileURLWithPath: entry.appPath, isDirectory: true))
	}

	func clear() {
		self.log.clear()
		self.reload()
	}
}

/// A step of undoing an update that waits for the user.
private struct UndoRequest: Identifiable {
	enum Step { case quit, confirm }
	let entry: UpdateLogEntry
	let step: Step
	var id: String { "\(self.entry.id)-\(self.step)" }
}

/// Undoes an update: asks first, quits the app if it is open, and says why when it did not work.
struct UndoUpdateAlerts: ViewModifier {
	let model: UpdateLogModel
	/// The update to undo. Setting it starts the questions.
	@Binding var entry: UpdateLogEntry?
	@State private var request: UndoRequest?
	@State private var failure: String?

	func body(content: Content) -> some View {
		content
			.onChange(of: self.entry) { _, entry in
				guard let entry else { return }
				self.entry = nil
				self.request = UndoRequest(entry: entry, step: self.model.isRunning(entry) ? .quit : .confirm)
			}
			.alert(self.request.map { self.title(for: $0) } ?? "", isPresented: Binding(get: { self.request != nil }, set: { if !$0 { self.request = nil } }), presenting: self.request) { request in
				switch request.step {
				case .quit:
					Button(NSLocalizedString("QuitAndRestoreAction", value: "Quit and Restore", comment: "Button that quits the app and restores the earlier version.")) { self.quitAndRestore(request.entry) }
				case .confirm:
					Button(NSLocalizedString("RestoreBackupAction", value: "Restore", comment: "Button that restores an earlier version.")) { self.restore(request.entry) }
				}
				Button(NSLocalizedString("CancelAction", comment: "Cancel button"), role: .cancel) {}
			} message: { request in
				Text(self.message(for: request))
			}
			.alert(NSLocalizedString("RestoreFailedTitle", value: "The earlier version could not be restored", comment: "Title of the alert shown when restoring failed."), isPresented: Binding(get: { self.failure != nil }, set: { if !$0 { self.failure = nil } })) {
				Button(NSLocalizedString("DoneAction", value: "Done", comment: "Button that closes the update history sheet.")) {}
			} message: {
				Text(self.failure ?? "")
			}
	}

	private func title(for request: UndoRequest) -> String {
		switch request.step {
		case .quit:
			String(format: NSLocalizedString("QuitBeforeRestoreTitle", value: "Quit %@?", comment: "Title of the alert asking to quit an app before restoring it."), request.entry.appName)
		case .confirm:
			String(format: NSLocalizedString("RestoreBackupConfirmTitle", value: "Restore %1$@ %2$@?", comment: "Title of the confirmation before an earlier version is restored. Parameters: app name, version."), request.entry.appName, self.model.backupVersionText(for: request.entry))
		}
	}

	private func message(for request: UndoRequest) -> String {
		switch request.step {
		case .quit:
			return String(format: NSLocalizedString("QuitBeforeRestoreMessage", value: "%@ is open. It must be quit before the earlier version can be restored.", comment: "Message of the alert asking to quit an app before restoring it."), request.entry.appName)
		case .confirm:
			var text = String(format: NSLocalizedString("RestoreBackupConfirmMessage", value: "The installed version %@ will be moved to the Trash.", comment: "Message of the restore confirmation. The parameter is the installed version."), self.model.installedVersionText(for: request.entry))
			if request.entry.method == .homebrew {
				text += " " + NSLocalizedString("RestoreBackupHomebrewNote", value: "Homebrew still lists the newer version and will offer the update again.", comment: "Added to the restore confirmation for apps updated through Homebrew.")
			}
			return text
		}
	}

	private func quitAndRestore(_ entry: UpdateLogEntry) {
		Task {
			if await self.model.quit(entry) {
				self.restore(entry)
			} else {
				self.failure = String(format: NSLocalizedString("QuitFailedMessage", value: "%@ could not be quit. Quit it yourself and try again.", comment: "Error shown when an app did not quit in time."), entry.appName)
			}
		}
	}

	private func restore(_ entry: UpdateLogEntry) {
		Task {
			do {
				try await self.model.restore(entry)
			} catch {
				self.failure = error.localizedDescription
			}
		}
	}
}

/// The button that undoes an update. It is only there for an update that can be undone.
struct UndoUpdateButton: View {
	let model: UpdateLogModel
	let entry: UpdateLogEntry
	let action: () -> Void

	var body: some View {
		if self.model.canUndo(self.entry) {
			Button(NSLocalizedString("UndoUpdateAction", value: "Undo", comment: "Button in the update history that restores the version before an update."), action: self.action)
				.buttonStyle(.glass)
				.fixedSize()
				.accessibilityLabel(String(format: NSLocalizedString("UndoUpdateAccessibility", value: "Undo update of %@", comment: "Accessibility label of the undo button. The parameter is the app name."), self.entry.appName))
		}
	}
}

/// The texts that say how an update came about and what became of it.
enum UpdateLogText {
	static var automatic: String { NSLocalizedString("UpdateLogAutomatic", value: "Automatic", comment: "Tag in the update history for an update Tidemark installed by itself.") }

	/// Who installed the update, and whether Tidemark started it by itself.
	static func method(of entry: UpdateLogEntry) -> String {
		return entry.isAutomatic == true ? "\(entry.method.title) · \(self.automatic)" : entry.method.title
	}

	/// What became of the update. `nil` if it was installed and still is.
	static func outcome(of entry: UpdateLogEntry) -> String? {
		switch entry.outcome {
		case .restored: NSLocalizedString("UpdateLogRestored", value: "Restored", comment: "Shown in the update history for an update that was undone.")
		case .blocked: NSLocalizedString("UpdateLogBlocked", value: "Not installed", comment: "Shown in the update history for an update that Tidemark did not install because of its signature.")
		case .skippedUnverified: NSLocalizedString("UpdateLogSkippedUnverified", value: "Not installed: could not verify the developer", comment: "Shown in the update history for an automatic update that was skipped because the developer could not be verified.")
		case .skippedNoBackup: NSLocalizedString("UpdateLogSkippedNoBackup", value: "Not installed: no backup could be made", comment: "Shown in the update history for an automatic update that was skipped because no backup could be made.")
		case .failed: NSLocalizedString("UpdateLogFailed", value: "Failed", comment: "Shown in the update history for an automatic update that failed.")
		case nil: nil
		}
	}
}

/// The list of updates installed by Tidemark.
struct UpdateLogView: View {
	let model: UpdateLogModel
	@State private var confirmsClearing = false
	@State private var undoing: UpdateLogEntry?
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
					systemImage: "list.bullet",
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
		.frame(minWidth: 520, idealWidth: 560, minHeight: 380, idealHeight: 460)
		.modifier(UndoUpdateAlerts(model: self.model, entry: self.$undoing))
	}

	private func row(_ entry: UpdateLogEntry) -> some View {
		HStack(spacing: 12) {
			HStack(spacing: 12) {
				FileIconView(path: entry.appPath, size: 32)
				VStack(alignment: .leading, spacing: 2) {
					Text(entry.appName).fontWeight(.semibold)
					Text(entry.compactVersions)
						.font(.subheadline)
						.monospacedDigit()
						.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
					if let outcome = UpdateLogText.outcome(of: entry) {
						Text(outcome)
							.font(.subheadline)
							.foregroundStyle(Color(nsColor: entry.outcome == .restored ? Theme.Color.secondaryText : Theme.Color.warningText))
							.fixedSize(horizontal: false, vertical: true)
					}
				}
				Spacer(minLength: 8)
				VStack(alignment: .trailing, spacing: 2) {
					Text(entry.date.formatted(date: .abbreviated, time: .shortened))
					Text(UpdateLogText.method(of: entry))
				}
				.font(.subheadline)
				.foregroundStyle(Color(nsColor: Theme.Color.secondaryText))
			}
			// The texts are read as one element; the undo button stays a separate, reachable control.
			.accessibilityElement(children: .combine)
			UndoUpdateButton(model: self.model, entry: entry) { self.undoing = entry }
		}
		.padding(.vertical, 4)
		.accessibilityElement(children: .contain)
	}
}
