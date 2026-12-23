//
//  UpdateArchiveInspector.swift
//  Latest
//

import Foundation
import os

enum InspectionError: Error, Equatable {
	case unsupportedFormat
	case extractionFailed(String)
	case appNotFound
	case timedOut
	case downloadFailed(String)

	/// A short description for the log. Contains no paths.
	var logDescription: String {
		switch self {
		case .unsupportedFormat: "unsupported archive format"
		case .extractionFailed(let reason): "extraction failed: \(reason)"
		case .appNotFound: "app not found in archive"
		case .timedOut: "timed out"
		case .downloadFailed(let reason): "download failed: \(reason)"
		}
	}
}

/// Finds an app in an update archive and reads its code signature. Nothing from the archive is ever executed.
enum UpdateArchiveInspector {

	typealias SignatureReader = (URL) -> CodeSignatureInfo

	private static let maximumDepth = 3
	private static let tarSuffixes = [".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz", ".tar.xz", ".txz"]

	private enum Format { case zip, tar, dmg, app, unsupported }

	/// Everything happens in one private folder inside `workingDirectory`, which is always removed afterwards.
	/// Disk images are always detached.
	static func inspect(archive: URL, bundleIdentifier: String, timeout: TimeInterval = 300,
						workingDirectory: URL = FileManager.default.temporaryDirectory,
						reader: SignatureReader = CodeSignatureInfo.readUpdate(at:)) -> Result<CodeSignatureInfo, InspectionError> {
		let format = self.format(of: archive)
		if format == .unsupported { return .failure(.unsupportedFormat) }

		let fileManager = FileManager.default
		let folder = workingDirectory.appendingPathComponent("TidemarkInspection-\(UUID().uuidString)", isDirectory: true)
		defer { try? fileManager.removeItem(at: folder) }
		do {
			try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
		} catch {
			return .failure(.extractionFailed("working folder"))
		}

		let deadline = Date().addingTimeInterval(timeout)
		func remaining() -> TimeInterval { max(deadline.timeIntervalSinceNow, 0.1) }

		let root: URL
		switch format {
		case .app:
			root = archive
		case .zip:
			if let failure = self.extract("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path], timeout: remaining()) { return .failure(failure) }
			root = folder
		case .tar:
			if let failure = self.extract("/usr/bin/tar", ["-xf", archive.path, "-C", folder.path], timeout: remaining()) { return .failure(failure) }
			root = folder
		case .dmg:
			return self.inspectDiskImage(archive, bundleIdentifier: bundleIdentifier, folder: folder, remaining: remaining, reader: reader)
		case .unsupported:
			return .failure(.unsupportedFormat)
		}

		return self.read(in: root, bundleIdentifier: bundleIdentifier, reader: reader)
	}


	/// Unpacks the archive and leaves the app with the given bundle identifier inside `folder`, which the caller removes.
	///
	/// Zip files and tar archives are unpacked into the folder, disk images are mounted read only, the app is copied
	/// out and the image is always detached. The app is never opened or run.
	static func extractApp(archive: URL, bundleIdentifier: String, into folder: URL, timeout: TimeInterval = 300) -> Result<URL, InspectionError> {
		let format = self.format(of: archive)
		if format == .unsupported { return .failure(.unsupportedFormat) }

		let fileManager = FileManager.default
		do {
			try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
		} catch {
			return .failure(.extractionFailed("working folder"))
		}

		let deadline = Date().addingTimeInterval(timeout)
		func remaining() -> TimeInterval { max(deadline.timeIntervalSinceNow, 0.1) }

		switch format {
		case .zip:
			if let failure = self.extract("/usr/bin/ditto", ["-x", "-k", archive.path, folder.path], timeout: remaining()) { return .failure(failure) }
		case .tar:
			if let failure = self.extract("/usr/bin/tar", ["-xf", archive.path, "-C", folder.path], timeout: remaining()) { return .failure(failure) }
		case .app:
			let target = folder.appendingPathComponent(archive.lastPathComponent, isDirectory: true)
			if let failure = self.extract("/usr/bin/ditto", [archive.path, target.path], timeout: remaining()) { return .failure(failure) }
		case .dmg:
			let scratch = folder.appendingPathComponent(".image-\(UUID().uuidString)", isDirectory: true)
			defer { try? fileManager.removeItem(at: scratch) }
			do {
				try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
			} catch {
				return .failure(.extractionFailed("working folder"))
			}
			return self.withMountedDiskImage(archive, in: scratch, remaining: remaining) { mountPoints in
				for mountPoint in mountPoints {
					guard let app = self.findApp(withBundleIdentifier: bundleIdentifier, in: mountPoint) else { continue }
					let target = folder.appendingPathComponent(app.lastPathComponent, isDirectory: true)
					if let failure = self.extract("/usr/bin/ditto", [app.path, target.path], timeout: remaining()) {
						try? fileManager.removeItem(at: target)
						return .failure(failure)
					}
					return .success(target)
				}
				return .failure(.appNotFound)
			}
		case .unsupported:
			return .failure(.unsupportedFormat)
		}

		guard let app = self.findApp(withBundleIdentifier: bundleIdentifier, in: folder) else { return .failure(.appNotFound) }
		return .success(app)
	}


	// MARK: - Formats

	private static func format(of url: URL) -> Format {
		let name = url.lastPathComponent.lowercased()
		var isDirectory: ObjCBool = false
		let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
		if exists, isDirectory.boolValue {
			return name.hasSuffix(".app") ? .app : .unsupported
		}
		if name.hasSuffix(".pkg") || name.hasSuffix(".mpkg") { return .unsupported }
		if name.hasSuffix(".zip") { return .zip }
		if self.tarSuffixes.contains(where: { name.hasSuffix($0) }) { return .tar }
		if name.hasSuffix(".dmg") { return .dmg }
		return self.sniff(url)
	}

	/// Recognizes zip files and disk images without a file extension.
	private static func sniff(_ url: URL) -> Format {
		guard let handle = try? FileHandle(forReadingFrom: url) else { return .unsupported }
		defer { try? handle.close() }
		if let head = try? handle.read(upToCount: 4), head == Data([0x50, 0x4B, 0x03, 0x04]) { return .zip }
		// A disk image ends with a 512 byte trailer that starts with "koly".
		if let size = try? handle.seekToEnd(), size >= 512, (try? handle.seek(toOffset: size - 512)) != nil,
		   let trailer = try? handle.read(upToCount: 4), trailer == Data("koly".utf8) { return .dmg }
		return .unsupported
	}

	private static func extract(_ tool: String, _ arguments: [String], timeout: TimeInterval) -> InspectionError? {
		let result = ProcessRunner.run(URL(fileURLWithPath: tool), arguments: arguments, timeout: timeout)
		if result.timedOut { return .timedOut }
		guard result.succeeded else { return .extractionFailed(String(result.errorString.suffix(200))) }
		return nil
	}

	private static func inspectDiskImage(_ image: URL, bundleIdentifier: String, folder: URL, remaining: () -> TimeInterval, reader: SignatureReader) -> Result<CodeSignatureInfo, InspectionError> {
		return self.withMountedDiskImage(image, in: folder, remaining: remaining) { mountPoints in
			var lastError = InspectionError.appNotFound
			for mountPoint in mountPoints {
				switch self.read(in: mountPoint, bundleIdentifier: bundleIdentifier, reader: reader) {
				case .success(let info): return .success(info)
				case .failure(let error): lastError = error
				}
			}
			return .failure(lastError)
		}
	}

	/// Mounts the disk image read only inside `folder`, runs `body` with the mount points and always detaches the image.
	private static func withMountedDiskImage<T>(_ image: URL, in folder: URL, remaining: () -> TimeInterval, body: ([URL]) -> Result<T, InspectionError>) -> Result<T, InspectionError> {
		let hdiutil = URL(fileURLWithPath: "/usr/bin/hdiutil")
		let mountParent = folder.appendingPathComponent("mnt", isDirectory: true)
		do {
			try FileManager.default.createDirectory(at: mountParent, withIntermediateDirectories: true)
		} catch {
			return .failure(.extractionFailed("mount folder"))
		}

		// "Y" answers a license agreement, which would otherwise block forever.
		let attach = ProcessRunner.run(hdiutil, arguments: ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-noverify", "-mountrandom", mountParent.path, "-plist"], input: Data("Y\n".utf8), timeout: remaining())
		let mountPoints = self.mountPoints(inPlist: attach.output)
		// Whatever got mounted is detached, also when the command failed or ran out of time.
		defer {
			for mountPoint in mountPoints {
				let detach = ProcessRunner.run(hdiutil, arguments: ["detach", mountPoint, "-force"], timeout: 60)
				if !detach.succeeded { Logger.update.error("A disk image used to check an update could not be detached") }
			}
		}

		if attach.timedOut { return .failure(.timedOut) }
		guard attach.succeeded, !mountPoints.isEmpty else { return .failure(.extractionFailed(String(attach.errorString.suffix(200)))) }

		// A symlinked mount point would let the search leave the folder: only mount points below the private folder count.
		let prefix = mountParent.resolvingSymlinksInPath().path + "/"
		let allowed = mountPoints.filter { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.hasPrefix(prefix) }
		guard !allowed.isEmpty else { return .failure(.extractionFailed("unexpected mount point")) }

		return body(allowed.map { URL(fileURLWithPath: $0, isDirectory: true) })
	}

	private static func mountPoints(inPlist data: Data) -> [String] {
		guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
			  let entities = plist["system-entities"] as? [[String: Any]] else { return [] }
		return entities.compactMap { $0["mount-point"] as? String }
	}


	// MARK: - Finding the app

	private static func read(in root: URL, bundleIdentifier: String, reader: SignatureReader) -> Result<CodeSignatureInfo, InspectionError> {
		guard let app = self.findApp(withBundleIdentifier: bundleIdentifier, in: root) else { return .failure(.appNotFound) }
		return .success(reader(app))
	}

	/// Breadth first, a few levels deep. Apps are not entered and symbolic links are not followed.
	static func findApp(withBundleIdentifier bundleIdentifier: String, in root: URL) -> URL? {
		let fileManager = FileManager.default
		if root.pathExtension.lowercased() == "app", self.bundleIdentifier(ofApp: root) == bundleIdentifier { return root }

		let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
		var level = [root]
		for _ in 0..<self.maximumDepth {
			var next: [URL] = []
			for directory in level {
				let children = ((try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [])) ?? [])
					.sorted { $0.lastPathComponent < $1.lastPathComponent }
				for child in children {
					guard let values = try? child.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true, values.isDirectory == true else { continue }
					if child.pathExtension.lowercased() == "app" {
						if self.bundleIdentifier(ofApp: child) == bundleIdentifier { return child }
					} else {
						next.append(child)
					}
				}
			}
			level = next
		}
		return nil
	}

	private static func bundleIdentifier(ofApp app: URL) -> String? {
		let plist = app.appendingPathComponent("Contents/Info.plist")
		guard let data = try? Data(contentsOf: plist),
			  let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return nil }
		return info["CFBundleIdentifier"] as? String
	}

}


/// Downloads an update archive, so it can be inspected before Sparkle installs it.
enum UpdateArchiveDownloader {

	/// A running download.
	final class Handle: @unchecked Sendable {
		fileprivate var task: URLSessionDownloadTask?
		fileprivate var finishWithCancellation: (() -> Void)?
		private let lock = NSLock()
		private var cancelled = false

		var isCancelled: Bool {
			self.lock.lock()
			defer { self.lock.unlock() }
			return self.cancelled
		}

		func cancel() {
			self.lock.lock()
			self.cancelled = true
			let task = self.task, finish = self.finishWithCancellation
			self.lock.unlock()
			task?.cancel()
			finish?()
		}
	}

	/// Downloads the file into a new private folder and reports where it is.
	///
	/// The folder that contains the returned file belongs to the caller, who removes it when done.
	/// The completion handler is called exactly once, on a background queue.
	///
	/// With `allowsRedirect` every redirect is checked first, and a refused one fails the download.
	/// `nil` follows all redirects.
	@discardableResult
	static func download(from url: URL, progress: @escaping @Sendable (Int64, Int64) -> Void,
						 allowsRedirect: (@Sendable (URL) -> Bool)? = nil,
						 completion: @escaping @Sendable (Result<URL, InspectionError>) -> Void) -> Handle {
		let handle = Handle()
		guard let scheme = url.scheme?.lowercased(), ["http", "https", "file"].contains(scheme) else {
			DispatchQueue.global().async { completion(.failure(.downloadFailed("unsupported address"))) }
			return handle
		}

		let delegate = Delegate(progress: progress, allowsRedirect: allowsRedirect, completion: completion)
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForResource = 30 * 60
		let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
		delegate.session = session

		var name = url.lastPathComponent
		if name.isEmpty || name == "/" { name = "update" }
		delegate.fileName = name

		let task = session.downloadTask(with: url)
		handle.task = task
		handle.finishWithCancellation = { delegate.finish(.failure(.downloadFailed("cancelled"))) }
		task.resume()
		if handle.isCancelled { task.cancel(); delegate.finish(.failure(.downloadFailed("cancelled"))) }
		return handle
	}

	private final class Delegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
		let progress: @Sendable (Int64, Int64) -> Void
		let completion: @Sendable (Result<URL, InspectionError>) -> Void
		let allowsRedirect: (@Sendable (URL) -> Bool)?
		var session: URLSession?
		var fileName = "update"
		private let lock = NSLock()
		private var finished = false
		private var moved: Result<URL, InspectionError>?

		init(progress: @escaping @Sendable (Int64, Int64) -> Void, allowsRedirect: (@Sendable (URL) -> Bool)?, completion: @escaping @Sendable (Result<URL, InspectionError>) -> Void) {
			self.progress = progress
			self.allowsRedirect = allowsRedirect
			self.completion = completion
		}

		func finish(_ result: Result<URL, InspectionError>) {
			self.lock.lock()
			if self.finished { self.lock.unlock(); return }
			self.finished = true
			self.lock.unlock()
			self.session?.invalidateAndCancel()
			self.session = nil
			self.completion(result)
		}

		func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
			if let allowsRedirect = self.allowsRedirect, !(request.url.map(allowsRedirect) ?? false) {
				// Refusing ends the task with the redirect answer, which must not count as a download.
				self.finish(.failure(.downloadFailed("redirect not allowed")))
				completionHandler(nil)
				return
			}
			completionHandler(request)
		}

		func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
			self.progress(totalBytesWritten, max(totalBytesExpectedToWrite, totalBytesWritten))
		}

		func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
			// The file is deleted when this method returns, so it moves right here.
			if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
				self.moved = .failure(.downloadFailed("HTTP \(http.statusCode)"))
				return
			}
			let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TidemarkDownload-\(UUID().uuidString)", isDirectory: true)
			let target = folder.appendingPathComponent(self.fileName)
			do {
				try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
				try FileManager.default.moveItem(at: location, to: target)
				self.moved = .success(target)
			} catch {
				try? FileManager.default.removeItem(at: folder)
				self.moved = .failure(.downloadFailed("could not store the file"))
			}
		}

		func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
			if let error {
				self.finish(.failure(.downloadFailed((error as NSError).code == NSURLErrorCancelled ? "cancelled" : error.localizedDescription)))
				return
			}
			let result = self.moved ?? .failure(.downloadFailed("no file received"))
			// If the download was cancelled in the meantime, `finish` ignores this and the folder is removed here.
			self.lock.lock()
			let alreadyFinished = self.finished
			self.lock.unlock()
			if alreadyFinished, case .success(let file) = result { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
			self.finish(result)
		}
	}

}
