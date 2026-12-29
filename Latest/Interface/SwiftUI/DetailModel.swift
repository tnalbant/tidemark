//
//  DetailModel.swift
//  Latest
//

import Foundation
import Observation

/// What the release notes card shows.
enum NotesState {
	case none
	case loading
	case notes(NSAttributedString, isGenericChangelog: Bool)
	case failed(Error, retryURL: URL?)
}

typealias NotesLoader = (App, @escaping (ReleaseNotesProvider.ReleaseNotes) -> Void) -> Void

/// The app shown in the detail column and its release notes.
@MainActor @Observable
final class DetailModel {
	/// How many apps are selected when the user selected several.
	struct MultipleSelection: Equatable {
		let count: Int
		let updatableCount: Int
	}

	private(set) var app: App?
	private(set) var multipleSelection: MultipleSelection?
	private(set) var notes: NotesState = .none
	/// The newest update Tidemark installed for the shown app.
	private(set) var lastUpdate: UpdateLogEntry?

	/// The code signature of the shown app. `nil` until it has been read.
	private(set) var signature: CodeSignatureInfo?
	/// Whether the signature of the shown app is being read.
	private(set) var isLoadingSignature = false

	/// The "Hand Over to Homebrew" card. `nil` where it is not offered.
	let adoption: HomebrewAdoptModel?

	/// What is shown while no app is selected.
	var overview = ListOverview()

	/// Performs the commands for the shown app. Set by the window controller.
	@ObservationIgnored weak var list: AppListModel?

	/// The updates Tidemark installed, for the overview.
	@ObservationIgnored private(set) lazy var history = UpdateLogModel(log: self.updateLog, backupStore: self.backupStore)

	/// The last update of the shown app, as long as it can be undone.
	var undoableUpdate: UpdateLogEntry? { self.lastUpdate.flatMap { self.history.canUndo($0) ? $0 : nil } }

	/// Updates the selected apps. Set by the window controller.
	@ObservationIgnored var onUpdateSelected: (() -> Void)?

	@ObservationIgnored private let loader: NotesLoader
	@ObservationIgnored private let isGenericChangelog: (App) -> Bool
	@ObservationIgnored private let loadingDelay: Duration
	@ObservationIgnored private var loadingTask: Task<Void, Never>?
	/// Identifies the latest request. Results and spinners of earlier ones are dropped.
	@ObservationIgnored private var request = 0
	@ObservationIgnored private let updateLog: UpdateLog
	@ObservationIgnored private let backupStore: AppBackupStore
	@ObservationIgnored private var logObserver: NSObjectProtocol?
	@ObservationIgnored private let signatureStore: CodeSignatureStore
	@ObservationIgnored private var signatureRequest: CodeSignatureStore.Request?
	/// Identifies the latest signature request. Results of earlier ones are dropped.
	@ObservationIgnored private var signatureToken = 0

	init(loader: @escaping NotesLoader, loadingDelay: Duration = .milliseconds(200), isGenericChangelog: @escaping (App) -> Bool = { _ in false }, updateLog: UpdateLog = .shared, backupStore: AppBackupStore = .shared, signatureStore: CodeSignatureStore = .shared, adoption: HomebrewAdoptModel? = nil) {
		self.adoption = adoption
		self.updateLog = updateLog
		self.backupStore = backupStore
		self.signatureStore = signatureStore
		self.loader = loader
		self.loadingDelay = loadingDelay
		self.isGenericChangelog = isGenericChangelog
		self.logObserver = NotificationCenter.default.addObserver(forName: .updateLogDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.refreshLastUpdate() }
		}
	}

	deinit {
		if let logObserver { NotificationCenter.default.removeObserver(logObserver) }
	}

	private func refreshLastUpdate() {
		self.lastUpdate = self.app.flatMap { self.updateLog.entries(forBundleIdentifier: $0.bundleIdentifier).first }
	}

	convenience init() {
		let provider = ReleaseNotesProvider()
		self.init(loader: { provider.releaseNotes(for: $0, with: $1) }, isGenericChangelog: { provider.isGenericChangelog(for: $0) }, adoption: HomebrewAdoptModel())
	}

	/// Shows a summary of several selected apps instead of one app.
	func showMultipleSelection(count: Int, updatableCount: Int) {
		self.show(nil)
		self.multipleSelection = MultipleSelection(count: count, updatableCount: updatableCount)
	}

	func show(_ app: App?) {
		self.multipleSelection = nil
		let previous = self.app
		self.app = app
		self.adoption?.show(app)
		self.refreshLastUpdate()
		self.loadSignature(for: app, previous: previous)
		guard let app else {
			self.cancel()
			self.notes = .none
			return
		}
		// Newer information about the same release keeps the notes on screen while they are read again.
		let isSameRelease = previous?.releaseNotesCacheKey == app.releaseNotesCacheKey
		self.load(app, keepingNotes: isSameRelease)
	}

	private func loadSignature(for app: App?, previous: App?) {
		// A new version of the same app is a new cache key and is read again.
		if let app, let previous, previous.iconCacheKey == app.iconCacheKey, self.signature != nil || self.isLoadingSignature { return }
		self.signatureRequest?.cancel()
		self.signatureRequest = nil
		self.signatureToken += 1
		self.signature = nil
		self.isLoadingSignature = false
		guard let app else { return }
		let token = self.signatureToken
		self.isLoadingSignature = true
		self.signatureRequest = self.signatureStore.signature(for: app.fileURL, cacheKey: app.iconCacheKey) { [weak self] info in
			guard let self, self.signatureToken == token else { return }
			self.signature = info
			self.isLoadingSignature = false
			self.signatureRequest = nil
		}
	}

	func retry() {
		guard let app = self.app else { return }
		self.load(app, keepingNotes: false)
	}

	private func cancel() {
		self.request += 1
		self.loadingTask?.cancel()
	}

	private func load(_ app: App, keepingNotes: Bool) {
		self.cancel()
		// Nothing knows this app, so there are no notes to show. That is no error. And if the check itself failed,
		// the version card says why; the notes would only repeat it.
		if app.releaseNotes == nil, app.catalogHint != nil || app.checkFailed || app.error as? LatestError == .notManagedByHomebrew {
			self.notes = .none
			return
		}
		let request = self.request
		if case .loading = self.notes {
			// A spinner is already on screen: keep it instead of blanking the card.
		} else if !keepingNotes {
			self.notes = .none
			// Delay the spinner to avoid flickering.
			self.loadingTask = Task { [weak self, delay = self.loadingDelay] in
				try? await Task.sleep(for: delay)
				guard !Task.isCancelled, let self, self.request == request else { return }
				self.notes = .loading
			}
		}
		self.loader(app) { [weak self] result in
			MainActor.assumeIsolated {
				guard let self, self.request == request else { return }
				self.loadingTask?.cancel()
				switch result {
				case .success(let text):
					self.notes = .notes(ReleaseNotesFormatter.format(text), isGenericChangelog: self.isGenericChangelog(app))
				case .failure(let error):
					// Only notes loaded from a page can succeed on a second try.
					var pageURL: URL?
					if case .url(let url)? = app.releaseNotes, ["http", "https"].contains(url.scheme?.lowercased()) {
						pageURL = url
					}
					self.notes = .failed(error, retryURL: pageURL)
				}
			}
		}
	}
}
