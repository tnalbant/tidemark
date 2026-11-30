//
//  Sparkle.swift
//  Latest
//
//  Created by Max Langer on 23.04.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

import Foundation

struct Sparke {
	
	/// The appcast channels Latest follows in addition to items without a channel.
	///
	/// Sparkle ignores every item that carries a `sparkle:channel` unless the updater allows that channel.
	/// Some apps (OBS, for example) tag even their regular releases as `stable`, so without this the newest
	/// release is skipped and an old untagged item is reported instead. Beta-like channels stay excluded.
	static let allowedChannels: Set<String> = ["stable", "release"]

	/// Returns the bundle of the app at the given location.
	///
	/// The location is used instead of the bundle identifier, because several copies of an app with the
	/// same identifier may exist (stable and beta, or a backup) and the identifier may resolve to the wrong one.
	static func hostBundle(at url: URL) -> Bundle? {
		guard let bundle = Bundle(url: url),
			  bundle.bundleURL.resolvingSymlinksInPath().standardizedFileURL == url.resolvingSymlinksInPath().standardizedFileURL else {
			return nil
		}
		return bundle
	}

	/// Returns the Sparkle feed url for the app at the given URL, if available.
	static func feedURL(from bundle: Bundle) -> URL? {
		guard let information = bundle.infoDictionary, let identifier = bundle.bundleIdentifier else {
			return nil
		}

		if let urlString = information["SUFeedURL"] as? String, let feedURL = URL(string: urlString.unquoted)  {
			// Only web feeds. Plain HTTP is kept so the check fails visibly (App Transport Security
			// blocks it); `file:` and other schemes would let an app point Tidemark at local files.
			guard ["https", "http"].contains(feedURL.scheme?.lowercased() ?? "") else { return nil }
			return feedURL
		} else { // Maybe the app is built using DevMate
			// Check for the DevMate framework
			let frameworksURL = URL(fileURLWithPath: bundle.bundlePath, isDirectory: true).appendingPathComponent("Contents").appendingPathComponent("Frameworks")
			
			let frameworks = try? FileManager.default.contentsOfDirectory(atPath: frameworksURL.path)
			if !(frameworks?.contains(where: { $0.contains("DevMateKit") }) ?? false) {
				return nil
			}
			
			// The app uses Devmate, so lets get the appcast from their servers
			guard var feedURL = URL(string: "https://updates.devmate.com") else {
				return nil
			}
			
			feedURL.appendPathComponent(identifier)
			feedURL.appendPathExtension("xml")
			
			return feedURL
		}
	}
	
}

fileprivate extension String {
	
	/// Returns the string with quotation marks trimmed.
	var unquoted: String {
		return NSString(string: self).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
	}
	
}
