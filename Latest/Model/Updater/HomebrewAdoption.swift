//
//  HomebrewAdoption.swift
//  Latest
//

import Foundation
import Observation
import os

/// Decides whether an app can be handed over to Homebrew with `brew install --cask --adopt`.
///
/// Homebrew adopts an app that already exists and never replaces it. From then on the app counts as installed
/// through Homebrew, and Tidemark updates it through Homebrew like any other cask.
enum HomebrewAdoption {

	enum Eligibility: Equatable {
		case eligible(token: String)
		case notEligible
	}

	/// The folder Homebrew adopts into by default.
	static let applicationsDirectory = "/Applications"

	/// Whether the conditions that do not need the cask list hold: Homebrew is installed, nothing else updates the app,
	/// and the app is directly in the applications folder.
	static func passesBasicChecks(_ bundle: App.Bundle, brew: URL? = HomebrewUpdateOperation.brewURL, applicationsDirectory: String = applicationsDirectory) -> Bool {
		guard brew != nil else { return false }
		// Sparkle and App Store apps keep their own updater, Homebrew apps are already managed.
		guard bundle.source == .none || bundle.source == .vendor else { return false }
		return bundle.fileURL.deletingLastPathComponent().standardizedFileURL.path == applicationsDirectory
	}

	/// Whether the app can be handed over, and under which cask token.
	///
	/// The repository must hold its cask list already (or still be loading, which `HomebrewAdoptionStore` waits for).
	static func eligibility(for bundle: App.Bundle, repository: UpdateRepository, brew: URL? = HomebrewUpdateOperation.brewURL, applicationsDirectory: String = applicationsDirectory, isInstalled: (String) -> Bool = { HomebrewUpdateOperation.isInstalled(caskToken: $0) }) -> Eligibility {
		guard passesBasicChecks(bundle, brew: brew, applicationsDirectory: applicationsDirectory) else { return .notEligible }
		guard let entry = repository.adoptionEntry(for: bundle) else { return .notEligible }
		guard HomebrewUpdateOperation.isValid(caskToken: entry.token), !isInstalled(entry.token) else { return .notEligible }
		return .eligible(token: entry.token)
	}

	/// The arguments for adopting the app into Homebrew.
	static func installArguments(forCaskToken token: String) -> [String]? {
		HomebrewUpdateOperation.isValid(caskToken: token) ? ["install", "--cask", "--adopt", token] : nil
	}
}

extension UpdateRepository {

	/// The cask for the app, if it is certain to be the same app.
	///
	/// Stricter than `entry(for:)`, which also guesses: the cask must list the app's file name, and, if it lists bundle
	/// identifiers at all, the app's identifier. Handing an app over to the wrong cask would make Tidemark update it with another product.
	func adoptionEntry(for bundle: App.Bundle) -> Entry? {
		guard let entry = self.entry(for: bundle) else { return nil }
		let name = bundle.fileURL.lastPathComponent.lowercased()
		guard entry.names.contains(where: { $0.lowercased() == name }) else { return nil }
		guard entry.bundleIdentifiers.isEmpty else {
			let identifier = bundle.bundleIdentifier.lowercased()
			return entry.bundleIdentifiers.contains { $0.lowercased() == identifier } ? entry : nil
		}
		return entry
	}
}


// MARK: - Store

/// Looks up whether apps can be handed over, and remembers the answers for the session.
@MainActor
final class HomebrewAdoptionStore {

	static let shared = HomebrewAdoptionStore()

	private let makeRepository: () -> UpdateRepository
	private var repository: UpdateRepository?
	private var cache = [String: HomebrewAdoption.Eligibility]()
	private let brew: () -> URL?
	private let installedCheck: (String) -> Bool

	init(makeRepository: @escaping () -> UpdateRepository = { UpdateRepository.newRepository() }, brew: @escaping () -> URL? = { HomebrewUpdateOperation.brewURL }, isInstalled: @escaping (String) -> Bool = { HomebrewUpdateOperation.isInstalled(caskToken: $0) }) {
		self.makeRepository = makeRepository
		self.brew = brew
		self.installedCheck = isInstalled
	}

	/// Whether Homebrew manages the cask.
	func isInstalled(_ token: String) -> Bool { self.installedCheck(token) }

	private func key(for bundle: App.Bundle) -> String {
		"\(bundle.bundleIdentifier)|\(bundle.version.versionNumber ?? "")|\(bundle.version.buildNumber ?? "")|\(bundle.fileURL.path)"
	}

	/// Forgets what was found, so the next lookup looks at Homebrew again. Call it after an adoption.
	func invalidate() {
		self.cache.removeAll()
	}

	/// The answer for the app. The cask list is only loaded once an app passes the checks that do not need it.
	func eligibility(for bundle: App.Bundle) async -> HomebrewAdoption.Eligibility {
		let key = self.key(for: bundle)
		if let cached = self.cache[key] { return cached }
		let brew = self.brew()
		guard HomebrewAdoption.passesBasicChecks(bundle, brew: brew) else { return .notEligible }

		let repository: UpdateRepository
		if let existing = self.repository {
			repository = existing
		} else {
			repository = self.makeRepository()
			self.repository = repository
		}
		// The repository answers once its cask list is loaded.
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			repository.updateInfo(for: bundle) { _, _, _, _, _, _ in continuation.resume() }
		}
		let result = HomebrewAdoption.eligibility(for: bundle, repository: repository, brew: brew, isInstalled: self.installedCheck)
		self.cache[key] = result
		return result
	}
}


// MARK: - Operation

/// Hands an installed app over to Homebrew: `brew install --cask --adopt <token>`.
///
/// Homebrew keeps the installed app and refuses if it differs from the cask, so no backup is made.
class HomebrewAdoptOperation: UpdateOperation, @unchecked Sendable {

	private let caskToken: String
	private let brewResolver: () -> URL?
	private let timeout: TimeInterval
	private let cancellation = ProcessRunner.CancellationHandle()

	override var serialGroup: String? { "homebrew" }
	override var logMethod: UpdateLogEntry.Method? { nil }
	override var makesBackup: Bool { false }

	init(bundleIdentifier: String, appIdentifier: App.Bundle.Identifier, caskToken: String,
		 timeout: TimeInterval = HomebrewUpdateOperation.defaultTimeout,
		 brewResolver: @escaping () -> URL? = { HomebrewUpdateOperation.brewURL }) {
		self.caskToken = caskToken
		self.timeout = timeout
		self.brewResolver = brewResolver
		super.init(bundleIdentifier: bundleIdentifier, appIdentifier: appIdentifier)
	}

	private static var failedTitle: String {
		NSLocalizedString("HomebrewAdoptFailedError", value: "Homebrew could not take over this app", comment: "Error title when handing an app over to Homebrew failed.")
	}

	override func execute() {
		super.execute()

		guard let brew = brewResolver(), let arguments = HomebrewAdoption.installArguments(forCaskToken: caskToken) else {
			finish(with: LatestError.custom(title: Self.failedTitle, description: NSLocalizedString("HomebrewNotFoundError", value: "Homebrew is not installed.", comment: "Error description when brew could not be found.")))
			return
		}
		if isCancelled {
			finish()
			return
		}

		progressState = .installing
		let result = HomebrewUpdateOperation.runBrew(brew, arguments: arguments, timeout: timeout, cancellation: cancellation)

		if let launchError = result.launchError {
			finish(with: launchError)
		} else if result.timedOut {
			Logger.update.error("Homebrew did not finish adopting \(self.caskToken, privacy: .public) in time, terminating it")
			finish(with: LatestError.custom(title: Self.failedTitle, description: NSLocalizedString("HomebrewUpdateTimedOutError", value: "Homebrew took too long and was stopped.", comment: "Error description when brew did not finish in time.")))
		} else if isCancelled {
			finish()
		} else if result.status == 0 {
			DispatchQueue.main.async { MainActor.assumeIsolated { HomebrewAdoptionStore.shared.invalidate() } }
			finish()
		} else {
			finish(with: LatestError.custom(title: Self.failedTitle, description: String(result.outputString.suffix(600))))
		}
	}

	override func cancel() {
		super.cancel()
		cancellation.cancel()
	}
}


// MARK: - Model

/// The state of the "Hand Over to Homebrew" card for the shown app.
@MainActor @Observable
final class HomebrewAdoptModel {

	/// The cask the shown app can be handed over to. `nil` if it cannot.
	private(set) var token: String?
	/// Whether the hand over is running.
	private(set) var isRunning = false
	/// Whether another operation (an update) is running for the app, so a hand over must wait.
	private(set) var isBusy = false
	/// Whether the confirmation alert is shown.
	var showsConfirmation = false
	/// Why the last hand over failed.
	var failure: Error?
	/// The name of an app that was handed over in this session, until another app is shown.
	private(set) var handedOverAppName: String?

	@ObservationIgnored private(set) var app: App?
	@ObservationIgnored private let store: HomebrewAdoptionStore
	@ObservationIgnored private let queue: UpdateQueue
	@ObservationIgnored private let makeOperation: (App, String) -> UpdateOperation
	@ObservationIgnored private let observerToken = NSObject()
	@ObservationIgnored private var observedIdentifier: App.Bundle.Identifier?
	@ObservationIgnored private var isHandingOver = false
	@ObservationIgnored private var lookup = 0
	@ObservationIgnored private var handedOverToken: String?

	init(store: HomebrewAdoptionStore = .shared, queue: UpdateQueue = .shared, makeOperation: @escaping (App, String) -> UpdateOperation = { app, token in
		HomebrewAdoptOperation(bundleIdentifier: app.bundleIdentifier, appIdentifier: app.identifier, caskToken: token)
	}) {
		self.store = store
		self.queue = queue
		self.makeOperation = makeOperation
	}

	/// Shows the card state for the app, looking up whether it can be handed over.
	func show(_ app: App?) {
		let isOtherApp = app?.identifier != self.app?.identifier
		if isOtherApp {
			self.detach()
			self.token = nil
			self.isRunning = false
			self.isBusy = false
			self.isHandingOver = false
			self.handedOverAppName = nil
			self.handedOverToken = nil
		}
		self.app = app
		guard let app else {
			self.lookup += 1
			return
		}
		self.attach(to: app.identifier)
		self.refreshEligibility()
	}

	private func refreshEligibility() {
		guard let app else { return }
		self.lookup += 1
		let lookup = self.lookup
		let bundle = app.bundle
		Task { [weak self] in
			guard let self else { return }
			let result = await self.store.eligibility(for: bundle)
			guard self.lookup == lookup else { return }
			switch result {
			case .eligible(let token):
				self.token = token
			case .notEligible:
				self.token = nil
			}
		}
	}

	private func attach(to identifier: App.Bundle.Identifier) {
		guard self.observedIdentifier != identifier else { return }
		self.detach()
		self.observedIdentifier = identifier
		self.queue.addObserver(self.observerToken, to: identifier) { [weak self] progress in
			MainActor.assumeIsolated { self?.queueDidChange(progress) }
		}
	}

	private func detach() {
		guard let identifier = self.observedIdentifier else { return }
		self.queue.removeObserver(self.observerToken, for: identifier)
		self.observedIdentifier = nil
	}

	private func queueDidChange(_ progress: UpdateOperation.ProgressState) {
		let running: Bool
		switch progress {
		case .none, .error: running = false
		default: running = true
		}
		if self.isHandingOver {
			switch progress {
			case .error(let error):
				self.isHandingOver = false
				self.isRunning = false
				self.failure = error
			case .none:
				// Gone from the queue: finished, or cancelled.
				self.isHandingOver = false
				self.isRunning = false
				self.finishedHandOver()
			default:
				self.isRunning = true
			}
			self.isBusy = false
		} else {
			self.isBusy = running
		}
	}

	private func finishedHandOver() {
		self.store.invalidate()
		if let token = self.handedOverToken, self.store.isInstalled(token) {
			self.handedOverAppName = self.app?.name
		}
		self.refreshEligibility()
	}

	/// Asks for confirmation before handing the app over.
	func requestHandOver() {
		guard self.token != nil, !self.isRunning, !self.isBusy else { return }
		self.showsConfirmation = true
	}

	/// Hands the app over to Homebrew. Failures are reported in `failure`.
	func confirm() {
		self.showsConfirmation = false
		guard let app, let token, !self.isRunning, !self.queue.contains(app.identifier) else { return }
		self.isHandingOver = true
		self.isRunning = true
		self.handedOverToken = token
		self.queue.addOperation(self.makeOperation(app, token))
	}
}
