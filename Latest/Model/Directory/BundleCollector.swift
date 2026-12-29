//
//  BundleCollector.swift
//  Latest
//
//  Created by Max Langer on 07.03.24.
//  Copyright © 2024 Max Langer. All rights reserved.
//

import Foundation
import UniformTypeIdentifiers

/// Gathers apps at a given URL.
enum BundleCollector {
	
	/// Excluded subfolders that won't be checked.
	private static let excludedSubfolders = Set(["Setapp"])
	
	/// Set of bundles that should not be included in Latest.
	private static let excludedBundleIdentifiers = Set([
		// Safari Web Apps
		"com.apple.Safari.WebApp"
	])
	
	@available(macOS 11.0, *)
	private static let appExtension = UTType.applicationBundle.preferredFilenameExtension
	
	/// Returns a list of application bundles at the given URL.
	static func collectBundles(at url: URL) -> [App.Bundle] {
		let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
		
		var bundles = [App.Bundle]()
		while let bundleURL = enumerator?.nextObject() as? URL {
			guard !excludedSubfolders.contains(where: { bundleURL.path.contains($0) }) else {
				enumerator?.skipDescendants()
				continue
			}
			
			if bundleURL.pathExtension == appExtension, let bundle = bundle(forAppAt: bundleURL) {
				bundles.append(bundle)
			}
		}

		return bundles
	}
	
	
	// MARK: - Utilities
		
	/// Returns a bundle representation for the app at the given url, without Spotlight Metadata.
	static private func bundle(forAppAt url: URL) -> App.Bundle? {
		// Read Info.plist from disk. The shared `Bundle` instance caches its values and may show the
		// version from before an update. Its cache is also flushed below, and another thread flushing
		// it at the same time could make the values briefly disappear, so they are not taken from it.
		guard let info = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any],
			  let buildNumber = info["CFBundleVersion"] as? String,
			  let identifier = info["CFBundleIdentifier"] as? String,
			  let versionNumber = info["CFBundleShortVersionString"] as? String,
			  let appName = info["CFBundleName"] as? String else {
			return nil
		}
		
		// Other parts of the app read the shared bundle, e.g. Sparkle. They should see the new version, too.
		Bundle(url: url)?.flushCaches()

		// Tidemark updates itself, see `SelfUpdater`
		guard identifier != Bundle.main.bundleIdentifier else { return nil }

		// Find update source
		guard let source = UpdateCheckCoordinator.source(forAppAt: url) else {
			return nil
		}
		
		// Skip bundles which are explicitly excluded
		guard !excludedBundleIdentifiers.contains(where: { identifier.contains($0) }) else {
			return nil
		}
		
		// Build version. Skip bundle if no version is provided.
		let version = Version(versionNumber: VersionParser.parse(versionNumber: versionNumber), buildNumber: VersionParser.parse(buildNumber: buildNumber))
		guard !version.isEmpty else {
			return nil
		}
		
		// Create bundle
		let ownNames = [info["CFBundleDisplayName"] as? String, appName].compactMap { $0 }
		return App.Bundle(version: version, name: App.Bundle.finderName(at: url), otherNames: ownNames, bundleIdentifier: identifier, fileURL: url, source: source)
	}

}

fileprivate extension Bundle {
	
	/// Drops the cached Info.plist values, so the next read returns the version on disk.
	///
	/// (NS)Bundle caches its properties. After an app was updated, it would keep returning the old version.
	func flushCaches() {
		guard let flush = flushBundleCaches, let bundleRef = CFBundleCreate(.none, self.bundleURL as CFURL) else { return }
		flush(bundleRef)
	}
}

private typealias FlushBundleCaches = @convention(c) (CFBundle) -> Void

/// The private `_CFBundleFlushBundleCaches`, looked up when it is first needed.
///
/// A macOS without it yields `nil`: versions may then be read from the cache, but nothing crashes.
private let flushBundleCaches: FlushBundleCaches? = {
	// RTLD_DEFAULT: search every image the process has loaded.
	guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_CFBundleFlushBundleCaches") else { return nil }
	return unsafeBitCast(symbol, to: FlushBundleCaches.self)
}()
