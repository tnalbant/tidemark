//
//  UpdateQueue.swift
//  Latest
//
//  Created by Max Langer on 01.07.19.
//  Copyright © 2019 Max Langer. All rights reserved.
//

import Foundation

/// The queue where update operations are scheduled on.
class UpdateQueue: OperationQueue, @unchecked Sendable {
	
	// MARK: - Initialization
	override init() {
		super.init()
		
		self.maxConcurrentOperationCount = 3
	}
	
	/// The latest operation added for each serial group. Operations of one group run one after another.
	private var lastOperationInGroup = [String: Operation]()
	private let groupLock = NSLock()
	
	/// The shared instance of the queue.
	static let shared = UpdateQueue()
	
	
	// MARK: - Public Methods
	
	/// The handler forwarding the current progress state.
	typealias ProgressHandler = (_: App.Bundle.Identifier) -> Void
	
	/// Cancels the update operation for the given app.
	func cancelUpdate(for identifier: App.Bundle.Identifier) {
		guard let operation = self.operation(for: identifier) else { return }
		operation.cancel()
	}
	
	/// Cancels every update that can still be stopped safely. The others finish.
	func cancelCancellableUpdates() {
		for case let operation as UpdateOperation in self.operations where operation.progressState.isCancellable {
			operation.cancel()
		}
	}
	
	/// Whether the queue contains an update operation for the given app.
	func contains(_ identifier: App.Bundle.Identifier) -> Bool {
		return self.operation(for: identifier) != nil
	}
	
	/// Returns the state for a given app.
	func state(for identifier: App.Bundle.Identifier) -> UpdateOperation.ProgressState {
		return self.operation(for: identifier)?.progressState ?? .none
	}
	
	/// The state to show for an app: that of its running operation, or else how the last one failed.
	func displayState(for identifier: App.Bundle.Identifier) -> UpdateOperation.ProgressState {
		if let operation = self.operation(for: identifier) {
			return operation.progressState
		}
		return self.failures[identifier].map { .error($0) } ?? .none
	}

	/// The error of the last operation per app, kept until a new one reports. Only used on the main thread.
	private var failures = [App.Bundle.Identifier: Error]()

	override func addOperation(_ op: Operation) {
		// Abort if the operation is of an unknown type
		guard let operation = op as? UpdateOperation else {
			assertionFailure("Added unknown operation \(op.self) to update queue.")
			return
		}
		
		// Abort if the app is already in the queue
		if !self.contains(operation.appIdentifier) {
			// Concurrent Homebrew upgrades fight over Homebrew's lock, so they are chained.
			if let group = operation.serialGroup {
				self.groupLock.lock()
				if let previous = self.lastOperationInGroup[group], !previous.isFinished {
					operation.addDependency(previous)
				}
				self.lastOperationInGroup[group] = operation
				self.groupLock.unlock()
			}
			
			super.addOperation(op)
			
			operation.progressHandler = { identifier in
				self.notifyObservers(for: identifier)
			}
		}
	}
	
	
	// MARK: - Observer Handling
	
	/// The handler for notifying observers about changes to the update state.
	typealias ObserverHandler = (_: UpdateOperation.ProgressState) -> Void

	/// A mapping of observers associated with apps.
	private var observers = [App.Bundle.Identifier : [NSObject: ObserverHandler]]()
	
	/// Adds the observer if it is not already registered.
	func addObserver(_ observer: NSObject, to identifier: App.Bundle.Identifier, handler: @escaping ObserverHandler) {
		var observers = self.observers[identifier] ?? [:]
		
		// Only add the observer, if it is not already installed.
		guard observers[observer] == nil else {
			return
		}
		
		observers[observer] = handler
		
		// Call handler immediately to propagate initial state, including a failure nobody watched
		handler(self.displayState(for: identifier))
		
		// Update observers
		self.observers[identifier] = observers
	}
	
	/// Removes the observer.
	func removeObserver(_ observer: NSObject, for identifier: App.Bundle.Identifier) {
		self.observers[identifier]?.removeValue(forKey: observer)
	}
		
	/// Notifies observers about state changes.
	private func notifyObservers(for identifier: App.Bundle.Identifier) {
		let state = self.state(for: identifier)
		
		DispatchQueue.main.async {
			if case .error(let error) = state {
				self.failures[identifier] = error
			} else {
				self.failures[identifier] = nil
			}
			self.observers[identifier]?.forEach { (key: NSObject, handler: UpdateQueue.ObserverHandler) in
				handler(state)
			}
		}
	}
	
	
	// MARK: - Helper
	
	/// Returns the operation for the given app.
	private func operation(for identifier: App.Bundle.Identifier) -> UpdateOperation? {
		// Operations of other types can still reach the queue through `addOperations` or block
		// operations. They are ignored instead of crashing the app.
		return self.operations
			.lazy
			.compactMap({ $0 as? UpdateOperation })
			.first(where: { $0.appIdentifier == identifier })
	}
		
}
