//
//  ProcessRunner.swift
//  Latest
//

import Foundation

/// Runs a command line tool and waits for it, with a time limit.
enum ProcessRunner {

	struct Result {
		/// `nil` if the process could not be started.
		let status: Int32?
		let output: Data
		let errorOutput: Data
		let timedOut: Bool
		/// Why the process could not be started, if it could not.
		var launchError: Error? = nil

		var succeeded: Bool { self.status == 0 && !self.timedOut }
		var outputString: String { String(decoding: self.output, as: UTF8.self) }
		var errorString: String { String(decoding: self.errorOutput, as: UTF8.self) }
	}

	/// Lets another thread stop a running tool. Cancelling before the tool started keeps it from starting.
	final class CancellationHandle: @unchecked Sendable {
		private let lock = NSLock()
		private var process: Process?
		private var cancelled = false

		var isCancelled: Bool {
			self.lock.lock()
			defer { self.lock.unlock() }
			return self.cancelled
		}

		/// Terminates the tool if it is running.
		func cancel() {
			self.lock.lock()
			self.cancelled = true
			if let process, process.isRunning { process.terminate() }
			self.lock.unlock()
		}

		/// Starts the process unless cancelled. Returns whether it started.
		fileprivate func start(_ process: Process) throws -> Bool {
			self.lock.lock()
			defer { self.lock.unlock() }
			if self.cancelled { return false }
			try process.run()
			self.process = process
			return true
		}

		fileprivate func finish() {
			self.lock.lock()
			self.process = nil
			self.lock.unlock()
		}
	}

	/// Runs the tool. Both output streams are drained while it runs, so a chatty tool never blocks on a full pipe.
	/// Standard input is empty unless `input` is given. After the timeout the process is terminated, then killed.
	///
	/// With `mergeOutput` errors share the pipe of the output (and `errorOutput` stays empty), so the order of the lines is kept.
	/// A `cancellation` handle lets another thread terminate the tool.
	static func run(_ executable: URL, arguments: [String], input: Data? = nil, timeout: TimeInterval, environment: [String: String]? = nil, mergeOutput: Bool = false, cancellation: CancellationHandle? = nil) -> Result {
		let process = Process()
		process.executableURL = executable
		process.arguments = arguments
		if let environment { process.environment = environment }

		let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
		process.standardOutput = outPipe
		process.standardError = mergeOutput ? outPipe : errPipe
		process.standardInput = input == nil ? FileHandle.nullDevice : inPipe

		let out = Buffer(), err = Buffer()
		let outEOF = DispatchSemaphore(value: 0), errEOF = DispatchSemaphore(value: 0)
		func drain(_ pipe: Pipe, into buffer: Buffer, done: DispatchSemaphore) {
			pipe.fileHandleForReading.readabilityHandler = { handle in
				let data = handle.availableData
				if data.isEmpty {
					handle.readabilityHandler = nil
					done.signal()
				} else {
					buffer.append(data)
				}
			}
		}
		drain(outPipe, into: out, done: outEOF)
		if mergeOutput {
			errEOF.signal()
		} else {
			drain(errPipe, into: err, done: errEOF)
		}

		let exited = DispatchSemaphore(value: 0)
		process.terminationHandler = { _ in exited.signal() }

		do {
			let started: Bool
			if let cancellation {
				started = try cancellation.start(process)
			} else {
				try process.run()
				started = true
			}
			if !started {
				outPipe.fileHandleForReading.readabilityHandler = nil
				errPipe.fileHandleForReading.readabilityHandler = nil
				return Result(status: nil, output: Data(), errorOutput: Data(), timedOut: false)
			}
		} catch {
			outPipe.fileHandleForReading.readabilityHandler = nil
			errPipe.fileHandleForReading.readabilityHandler = nil
			return Result(status: nil, output: Data(), errorOutput: Data(), timedOut: false, launchError: error)
		}
		defer { cancellation?.finish() }

		if let input {
			let handle = inPipe.fileHandleForWriting
			DispatchQueue.global(qos: .utility).async {
				// A process that exits early closes the pipe: the write must not crash.
				try? handle.write(contentsOf: input)
				try? handle.close()
			}
		}

		var timedOut = false
		if exited.wait(timeout: .now() + timeout) == .timedOut {
			timedOut = true
			process.terminate()
			if exited.wait(timeout: .now() + 5) == .timedOut {
				kill(process.processIdentifier, SIGKILL)
				_ = exited.wait(timeout: .now() + 5)
			}
		}

		// Collect what is left, without waiting for stray child processes that keep the pipes open.
		_ = outEOF.wait(timeout: .now() + 2)
		_ = errEOF.wait(timeout: .now() + 2)
		outPipe.fileHandleForReading.readabilityHandler = nil
		errPipe.fileHandleForReading.readabilityHandler = nil

		return Result(status: timedOut ? nil : process.terminationStatus, output: out.data, errorOutput: err.data, timedOut: timedOut)
	}

	private final class Buffer: @unchecked Sendable {
		private let lock = NSLock()
		private var storage = Data()

		func append(_ data: Data) {
			self.lock.lock()
			self.storage.append(data)
			self.lock.unlock()
		}

		var data: Data {
			self.lock.lock()
			defer { self.lock.unlock() }
			return self.storage
		}
	}

}
