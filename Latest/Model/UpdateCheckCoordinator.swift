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
	
	private init() {
		NotificationCenter.default.addObserver(forName: .updateOperationDidFinish, object: nil, queue: .main) { [weak self] notification in
			guard let self, let identifier = notification.object as? App.Bundle.Identifier else { return }
			self.refreshAfterUpdate(of: identifier)
		}
	}
	
	
	// MARK: - Update Checking
	
	/// Whether the checker is currently waiting for the initial update check.
	private var waitForInitialCheck = true

	/// Whether an update check is currently running.
	private(set) var isChecking = false
	private var pendingLibraryBundles: [App.Bundle] = []
	private var pendingInitialCheck = false
	private var currentBundles: [App.Bundle] = []

	/// The outcome of the most recent full update check.
	private(set) var lastOutcome: UpdateCheckOutcome?

	private let scanLock = NSLock()
	private var completedChecks = 0
	private var failedChecks = 0

	private func resetScanCounters() {
		scanLock.lock()
		completedChecks = 0
		failedChecks = 0
		scanLock.unlock()
	}

	private func recordScanResult(_ result: Result<App.Update, Error>?) {
		guard let result else { return }

		scanLock.lock()
		completedChecks += 1
		if case .failure(let error) = result, error as? LatestError != .notManagedByHomebrew {
			failedChecks += 1
		}
		scanLock.unlock()
	}

	private func currentScanOutcome() -> UpdateCheckOutcome {
		scanLock.lock()
		defer { scanLock.unlock() }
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
				if self.pendingInitialCheck {
					self.pendingInitialCheck = false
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
		self.recheckLock.lock()
		self.pendingRechecks.insert(identifier)
		self.recheckLock.unlock()
		
		self.library.startQuery()
	}
	
	/// The data store updated apps should be passed to
	private let dataStore = AppDataStore()
	
	/// The queue to run update checks on.
	private let updateOperationQueue: OperationQueue = {
		let operationQueue = OperationQueue()
		
		// Allow 10 simultaneous updates
		operationQueue.maxConcurrentOperationCount = 10
		
		return operationQueue
	}()
	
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

		if self.waitForInitialCheck {
			self.waitForInitialCheck = false
			self.pendingInitialCheck = true
			self.library.startQuery()
			return true
		}

		self.runUpdateCheck(on: self.currentBundles, isFullCheck: true)
		return true
	}
	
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

	private func runUpdateCheck(on bundles: [App.Bundle], isFullCheck: Bool) {
		let repository = UpdateRepository.newRepository()
		let operations = bundles.compactMap { bundle in
			return Self.operation(forChecking: bundle, repository: repository) { result in
				self.didCheck(bundle, result)
			}
		}
		
		DispatchQueue.global().async {
			self.performUpdateCheck(with: operations, isFullCheck: isFullCheck)
		}
	}
	
	/// Performs update checks for the given check operations.
	private func performUpdateCheck(with operations: [UpdateCheckerOperation], isFullCheck: Bool) {
		assert(!Thread.current.isMainThread, "Must not be called on main thread.")
		
		// Inform delegate of update check
		if isFullCheck {
			DispatchQueue.main.async {
				self.progressDelegate?.updateChecker(self, didStartCheckingApps: operations.count)
			}
		}
		
		// Start update check
		self.updateOperationQueue.addOperations(operations, waitUntilFinished: true)
			
		DispatchQueue.main.async {
			// Update Checks finished
			self.isChecking = false
			if isFullCheck {
				let outcome = self.currentScanOutcome()
				self.lastOutcome = outcome
				if !outcome.isFailed {
					AutomationSettings.lastCheckDate = Date()
				}
				self.progressDelegate?.updateCheckerDidFinishCheckingForUpdates(self)
				NotificationCenter.default.post(name: .updateCheckDidFinish, object: self)
			}
			let pending = self.pendingLibraryBundles
			self.pendingLibraryBundles.removeAll()
			self.enqueueLibraryCheck(pending)
		}
	}
    
	/// Callback to notify that an app has been updated.
	private func didCheck(_ bundle: App.Bundle, _ update: Result<App.Update, Error>?) {
		self.recordScanResult(update)
		guard let update else { return }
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
	static func source(forAppAt url: URL) -> App.Source? {
		if isAppStoreApp(at: url) {
			return .appStore
		}

		return Self.availableOperations.first { $0.canPerformUpdateCheck(forAppAt: url) }?.sourceType
	}

	/// App Store apps remain visible as installed apps, but are never checked for updates.
	private static func isAppStoreApp(at url: URL) -> Bool {
		guard let bundle = Bundle(url: url), let receiptURL = bundle.appStoreReceiptURL else { return false }
		return FileManager.default.fileExists(atPath: receiptURL.path)
	}

	/// Returns the update check operation for the given app bundle.
	static func operation(forChecking bundle: App.Bundle, repository: UpdateRepository?, completion: @escaping UpdateCheckerOperation.UpdateCheckerCompletionBlock) -> UpdateCheckerOperation? {
		guard bundle.source != .appStore else { return nil }
		return Self.availableOperations.first { $0.sourceType == bundle.source }?.init(with: bundle, repository: repository, completionBlock: completion)
	}
	
}

extension Notification.Name {

	/// Posted when an update check starts.
	static let updateCheckDidStart = Notification.Name("UpdateCheckDidStart")

	/// Posted when an update check finishes.
	static let updateCheckDidFinish = Notification.Name("UpdateCheckDidFinish")

}