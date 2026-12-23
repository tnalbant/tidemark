//
//  UpdateCheckCoordinator.swift
//  Latest
//
//  Created by Max Langer on 07.04.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import Foundation
import os

/**
 Protocol that defines some methods on reporting the progress of the update checking process.
 */
protocol UpdateCheckProgressReporting : AnyObject {
    
	/// Indicates that the scan process has been started.
	func updateCheckerDidStartScanningForApps(_ updateChecker: UpdateCheckCoordinator)

	/**
	The process of checking apps for updates has started
	- parameter numberOfApps: The number of apps that will be checked
	*/
	func updateChecker(_ updateChecker: UpdateCheckCoordinator, didStartCheckingApps numberOfApps: Int)

	/// Indicates that a single app has been checked.
	func updateChecker(_ updateChecker: UpdateCheckCoordinator, didCheckApp: App)

	/// Called after the update checker finished checking for updates.
	func updateCheckerDidFinishCheckingForUpdates(_ updateChecker: UpdateCheckCoordinator)
	
}

/**
 UpdateCheckCoordinator handles the logic for checking for updates.
 Each new method of checking for updates should be implemented in its own extension and then included in the `updateMethods` array
 */
class UpdateCheckCoordinator {
    
    typealias UpdateCheckerCallback = (_ app: App.Bundle) -> Void
	
	/// The object holding the apps found by the checker.
	var appProvider: AppProviding {
		return self.dataStore
	}
        
	
	// MARK: - Initialization
	
	/// The shared instance of the update checker.
	static let shared = UpdateCheckCoordinator()
	
	private convenience init() {
		self.init(scanTimeout: UpdateCheckCoordinator.defaultScanTimeout)
	}
	
	/// How long a full scan may take before it is ended.
	static let defaultScanTimeout: TimeInterval = 180
	
	/// The time after which a scan that has not finished is ended.
	private let scanTimeout: TimeInterval
	
	/// Creates a coordinator with the given scan timeout. Used for testing.
	init(scanTimeout: TimeInterval) {
		self.scanTimeout = scanTimeout
		NotificationCenter.default.addObserver(forName: .updateOperationDidFinish, object: nil, queue: .main) { [weak self] notification in
			guard let self, let identifier = notification.object as? App.Bundle.Identifier else { return }
			self.refreshAfterUpdate(of: identifier)
		}
		NotificationCenter.default.addObserver(forName: .manualSourcesDidChange, object: nil, queue: .main) { [weak self] notification in
			guard let self, let bundleIdentifier = notification.object as? String else { return }
			self.recheck(bundleIdentifier: bundleIdentifier)
		}
	}
	
	
	// MARK: - Update Checking
	
	/// Whether an update check is currently running.
	private(set) var isChecking = false
	private var pendingLibraryBundles: [App.Bundle] = []
	/// Whether a full check waits for the library to read the apps from disk.
	private var pendingFullCheck = false
	private var currentBundles: [App.Bundle] = []

	/// The outcome of the most recent full update check.
	private(set) var lastOutcome: UpdateCheckOutcome?

	private let scanLock = NSLock()
	private var completedChecks = 0
	private var failedChecks = 0
	
	/// Identifies the running scan. Results of scans that were ended or replaced do not count.
	private var scanGeneration = 0

	private func resetScanCounters() {
		scanLock.lock()
		completedChecks = 0
		failedChecks = 0
		scanGeneration += 1
		scanLock.unlock()
	}
	
	private var currentScanGeneration: Int {
		scanLock.lock()
		defer { scanLock.unlock() }
		return scanGeneration
	}

	private func recordScanResult(_ result: Result<App.Update, Error>?, generation: Int) {
		guard let result else { return }

		scanLock.lock()
		guard generation == scanGeneration else {
			scanLock.unlock()
			return
		}
		completedChecks += 1
		// Apps without a usable Homebrew cask are an expected result, not a failed check.
		if case .failure(let error) = result, !Self.isExpectedNonResult(error) {
			failedChecks += 1
		}
		scanLock.unlock()
	}

	/// Whether an error describes an app that simply has nothing to check, rather than a failure.
	static func isExpectedNonResult(_ error: Error) -> Bool {
		switch error as? LatestError {
		case .notManagedByHomebrew, .onlyInCatalog, .versionSchemeMismatch:
			return true
		default:
			return false
		}
	}

	/// The outcome of the running scan. Operations that did not finish count as failed.
	private func currentScanOutcome(unfinishedChecks: Int = 0) -> UpdateCheckOutcome {
		scanLock.lock()
		defer { scanLock.unlock() }
		
		if unfinishedChecks > 0 {
			// Ending the scan makes late results irrelevant.
			scanGeneration += 1
			return UpdateCheckOutcome.make(completedChecks: completedChecks + unfinishedChecks, failedApps: failedChecks + unfinishedChecks)
		}
		return UpdateCheckOutcome.make(completedChecks: completedChecks, failedApps: failedChecks)
	}

	/// The delegate for the progress of the entire update checking progress
    weak var progressDelegate : UpdateCheckProgressReporting?
	
	/// The library containing all bundles loaded from disk.
	private lazy var library: AppLibrary = {
		return AppLibrary { bundles in
			DispatchQueue.main.async {
				self.currentBundles = bundles
				let newApps = self.dataStore.set(appBundles: Set(bundles))
				let recheckIdentifiers = self.takePendingRechecks()
				let recheckedApps = bundles.filter { recheckIdentifiers.contains($0.identifier) }
				if self.pendingFullCheck {
					self.pendingFullCheck = false
					self.runUpdateCheck(on: bundles, isFullCheck: true)
				} else {
					self.enqueueLibraryCheck(newApps.map({ $0.bundle }) + recheckedApps)
				}
			}
		}
	}()
	
	/// Identifiers of apps that should be checked again after a library refresh.
	///
	/// An update replaces the bundle on disk, so the version Latest knows about is stale until the
	/// library reads it again. The identifier is consumed by the next library update.
	private var pendingRechecks = Set<App.Bundle.Identifier>()
	private let recheckLock = NSLock()
	
	/// Removes and returns the identifiers that are waiting for a re-check.
	private func takePendingRechecks() -> Set<App.Bundle.Identifier> {
		self.recheckLock.lock()
		defer { self.recheckLock.unlock() }
		
		let identifiers = self.pendingRechecks
		self.pendingRechecks.removeAll()
		return identifiers
	}
	
	/// Re-reads the bundle of the given app and checks it for updates again.
	private func refreshAfterUpdate(of identifier: App.Bundle.Identifier) {
		// Updates that only happen in a unit test must not scan the Mac the test runs on.
		guard !AutoInstaller.isRunningTests else { return }
		
		self.recheckLock.lock()
		self.pendingRechecks.insert(identifier)
		self.recheckLock.unlock()
		
		self.library.startQuery()
	}
	
	/// Checks the app with the given bundle identifier again, e.g. after its manual source changed.
	func recheck(bundleIdentifier: String) {
		guard let bundle = self.currentBundles.first(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
		self.refreshAfterUpdate(of: bundle.identifier)
	}
	
	/// The data store updated apps should be passed to
	private let dataStore = AppDataStore()
	
	/// All apps that were found, whatever the list shows.
	var installedApps: [App] { Array(self.dataStore.apps) }
	
	/// Stops ignoring every app with the given bundle identifier, installed or not.
	func stopIgnoring(_ bundleIdentifier: String) { self.dataStore.stopIgnoring(bundleIdentifier) }
	
	/// The number of apps that are probably outdated, although nothing checks them.
	var probablyOutdatedCount: Int { self.dataStore.probablyOutdatedCount }
	
	/// Creates the queue for the checks of one scan. Every scan has its own, so operations that hang in an ended scan never block the next one.
	private func makeScanQueue() -> OperationQueue {
		let operationQueue = OperationQueue()
		
		// Allow 10 simultaneous updates
		operationQueue.maxConcurrentOperationCount = 10
		
		return operationQueue
	}
	
	/// Initiate the update check, if not already running.
	///
	/// - Returns: `true` if a new check was started, `false` if one was already running.
	@discardableResult
	func run() -> Bool {
		assert(Thread.isMainThread)
		guard !self.isChecking else { return false }
		self.isChecking = true
		self.resetScanCounters()

		self.progressDelegate?.updateCheckerDidStartScanningForApps(self)
		NotificationCenter.default.post(name: .updateCheckDidStart, object: self)

		// Apps can change without the library noticing, so every check starts with what is on disk now.
		self.pendingFullCheck = true
		self.library.startQuery()
		
		// A folder that does not answer, e.g. on a server that is gone, must not hold up the check forever.
		let generation = self.currentScanGeneration
		DispatchQueue.main.asyncAfter(deadline: .now() + Self.libraryTimeout) {
			guard self.pendingFullCheck, self.currentScanGeneration == generation else { return }
			Logger.update.error("Reading the installed apps did not finish in time, checking the known ones")
			self.pendingFullCheck = false
			self.runUpdateCheck(on: self.currentBundles, isFullCheck: true)
		}
		return true
	}
	
	/// How long a check waits for the installed apps to be read from disk.
	private static let libraryTimeout: TimeInterval = 60
	
	/// Performs the update check on the given bundles.
	private func enqueueLibraryCheck(_ bundles: [App.Bundle]) {
		guard !bundles.isEmpty else { return }
		if isChecking {
			pendingLibraryBundles.append(contentsOf: bundles)
		} else {
			isChecking = true
			resetScanCounters()
			runUpdateCheck(on: bundles, isFullCheck: false)
		}
	}

	/// Serial queue that prepares scans, so scans are still started in the order they were requested.
	private let scanSetupQueue = DispatchQueue(label: "com.tnalbant.Tidemark.ScanSetup", qos: .userInitiated)

	private func runUpdateCheck(on bundles: [App.Bundle], isFullCheck: Bool) {
		// The generation is read here, on the main thread that also started the scan, so it always belongs to this scan.
		let generation = self.currentScanGeneration

		// Listing Homebrew's Caskroom, loading the cask list from its cache file and reading every app's Info.plist,
		// product.json and app-update.yml (done by the operations' initializers) is disk work that must not block the
		// main thread. The initializers only read files, so they are safe to run off the main thread.
		self.scanSetupQueue.async {
			// The cask list is about 20 MB and only matters for apps that nothing else checks. Homebrew itself is not needed.
			let repository = bundles.contains { $0.source == .none } ? UpdateRepository.newRepository() : nil
			let operations = bundles.compactMap { bundle in
				return Self.operation(forChecking: bundle, repository: repository) { result in
					self.didCheck(bundle, result, generation: generation)
				}
			}

			self.performUpdateCheck(with: operations, isFullCheck: isFullCheck)
		}
	}
	
	/// Performs update checks for the given check operations.
	///
	/// Returns immediately. The scan ends when all operations finished or when the scan timeout elapsed, whichever comes first.
	func performUpdateCheck(with operations: [StatefulOperation], isFullCheck: Bool) {
		// Inform delegate of update check
		if isFullCheck {
			DispatchQueue.main.async {
				self.progressDelegate?.updateChecker(self, didStartCheckingApps: operations.count)
			}
		}
		
		let queue = self.makeScanQueue()
		let unfinished = { operations.filter { !$0.isFinished }.count }
		
		// Normal completion and the watchdog race for this; only the first one ends the scan.
		let end = OnceAction {
			let unfinishedChecks = unfinished()
			DispatchQueue.main.async {
				self.finishScan(isFullCheck: isFullCheck, unfinishedChecks: unfinishedChecks)
			}
		}
		
		queue.addOperations(operations, waitUntilFinished: false)
		
		DispatchQueue.global().async {
			queue.waitUntilAllOperationsAreFinished()
			end.perform()
		}
		DispatchQueue.global().asyncAfter(deadline: .now() + self.scanTimeout) {
			guard !operations.allSatisfy({ $0.isFinished }) else { return }
			Logger.update.error("Update check did not finish in time, ending it")
			end.perform()
			queue.cancelAllOperations()
		}
	}
	
	/// Ends the running scan on the main thread.
	private func finishScan(isFullCheck: Bool, unfinishedChecks: Int) {
		// Update Checks finished
		self.isChecking = false
		if isFullCheck {
			let outcome = self.currentScanOutcome(unfinishedChecks: unfinishedChecks)
			self.lastOutcome = outcome
			if !outcome.isFailed {
				AutomationSettings.lastCheckDate = Date()
			}
			AutomationSettings.recordCheckResult(failed: outcome.isFailed)
			self.progressDelegate?.updateCheckerDidFinishCheckingForUpdates(self)
			NotificationCenter.default.post(name: .updateCheckDidFinish, object: self)
		}
		let pending = self.pendingLibraryBundles
		self.pendingLibraryBundles.removeAll()
		self.enqueueLibraryCheck(pending)
	}
    
	/// Callback to notify that an app has been updated.
	private func didCheck(_ bundle: App.Bundle, _ update: Result<App.Update, Error>?, generation: Int) {
		self.recordScanResult(update, generation: generation)
		guard let update else { return }
		if case .failure(let error) = update, !Self.isExpectedNonResult(error) {
			Logger.update.notice("Could not check \(bundle.name, privacy: .public) [\(bundle.source.rawValue, privacy: .public)]: \(error.localizedDescription, privacy: .public)")
		}
		guard let app = self.dataStore.set(update, for: bundle) else {
			Logger.update.notice("Ignoring late update result for \(bundle.name, privacy: .public): app is gone or its installed version changed")
			return
		}
		UpdateHistory.record(app.remoteVersion, for: bundle.bundleIdentifier)

		if app.updateAvailable {
			let message = "Update available for \(app.name): \(app.version.versionNumber ?? "-") -> \(app.remoteVersion?.versionNumber ?? "-") [\(app.source.rawValue)]"
			Logger.update.notice("\(message, privacy: .public)")
		}
		
		DispatchQueue.main.async {
			self.progressDelegate?.updateChecker(self, didCheckApp: app)
		}
    }
	
}

// MARK: - Update Checking Operations

extension UpdateCheckCoordinator {
	
	/// List of available update checking operations.
	private static var availableOperations: [UpdateCheckerOperation.Type] {
		return [
			SparkleUpdateCheckerOperation.self,
			VendorUpdateCheckerOperation.self,
			HomebrewCheckerOperation.self
		]
	}

	/// Returns the update source for the app at the given url.
	///
	/// App Store apps are recognized first: their updates come from the store, even if the bundle also
	/// carries another updater.
	static func source(forAppAt url: URL) -> App.Source? {
		if AppStoreUpdateCheckerOperation.canPerformUpdateCheck(forAppAt: url) {
			return .appStore
		}

		return Self.availableOperations.first { $0.canPerformUpdateCheck(forAppAt: url) }?.sourceType
	}

	/// Returns the update check operation for the given app bundle.
	static func operation(forChecking bundle: App.Bundle, repository: UpdateRepository?, completion: @escaping UpdateCheckerOperation.UpdateCheckerCompletionBlock) -> UpdateCheckerOperation? {
		// A repository the user attached takes precedence over what Tidemark found by itself.
		if ManualSources.canAddSource(for: bundle.source), let gitHubRepository = ManualSources.repository(for: bundle.bundleIdentifier) {
			return GitHubReleaseCheckerOperation(with: bundle, gitHubRepository: gitHubRepository, completionBlock: completion)
		}
		if bundle.source == .appStore {
			return AppStoreUpdateCheckerOperation(with: bundle, repository: repository, completionBlock: completion)
		}
		return Self.availableOperations.first { $0.sourceType == bundle.source }?.init(with: bundle, repository: repository, completionBlock: completion)
	}
	
}

extension Notification.Name {

	/// Posted when an update check starts.
	static let updateCheckDidStart = Notification.Name("UpdateCheckDidStart")

	/// Posted when an update check finishes.
	static let updateCheckDidFinish = Notification.Name("UpdateCheckDidFinish")

}