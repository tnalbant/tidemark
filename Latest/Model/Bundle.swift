//
//  AppUpdater.swift
//  Latest
//
//  Created by Max Langer on 15.02.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import Cocoa

extension App {
	
	/// An object representing a single application that is available on the computer.
	class Bundle {
		
		typealias Identifier = URL
		
		/// The version currently present on the users computer
		let version: Version
		
		/// The display name of the app, as the Finder shows it
		let name: String
		
		/// The names the app gives itself where they differ from the display name. A search finds them, too.
		let otherNames: [String]
		
		/// The unique identifier of the bundle, equal to the URL of the bundle.
		let identifier: Identifier
		
		/// The bundle identifier of the app.
		let bundleIdentifier: String
		
		/// The url of the app on the users computer
		let fileURL: URL
		
		/// The date the bundle was last modified.
		let modificationDate: Date
		
		/// The source of the bundle (App Store, Sparkle...)
		let source: Source
		
		/// The processor architectures the app's executable supports.
		let architecture: ArchitectureSupport
		
		/// Creates a bundle. A `nil` architecture is detected from the app on disk.
		init(version: Version, name: String, otherNames: [String] = [], bundleIdentifier: String, fileURL: URL, source: Source, architecture: ArchitectureSupport? = nil) {
			self.version = version
			self.name = name
			self.otherNames = otherNames.filter { $0 != name }
			self.identifier = fileURL
			self.bundleIdentifier = bundleIdentifier
			self.fileURL = fileURL
			self.source = source
			self.architecture = architecture ?? MachOArchitecture.support(forAppAt: fileURL)
			
			let date = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
			self.modificationDate = date ?? Date.distantPast
		}


		// MARK: - Names
		
		/// The name the Finder shows for the app at the given URL, without the ".app".
		///
		/// Apps may call themselves differently: Visual Studio Code says "Code". The Finder's name is the one users know.
		static func finderName(at url: URL) -> String {
			let name = FileManager.default.displayName(atPath: url.path).precomposedStringWithCanonicalMapping
			return name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
		}
		
		/// Whether a search for the text finds the app, by the name shown or a name the app gives itself.
		func matches(_ query: String) -> Bool {
			return ([self.name] + self.otherNames).contains { $0.localizedCaseInsensitiveContains(query) }
		}
		
		
		// MARK: - Actions
		
		/// Opens the app and a given index
		func open() {
			// Open application asynchronously
			let configuration = NSWorkspace.OpenConfiguration()
			NSWorkspace.shared.open(self.fileURL, configuration: configuration, completionHandler: nil)
		}
		
		
		// MARK: - Secure Coding
		
		static var supportsSecureCoding: Bool {
			return true
		}
		
		required convenience init?(coder: NSCoder) {
			let versionNumber = coder.decodeObject(of: NSString.self, forKey: "versionNumber") as String?
			let buildNumber = coder.decodeObject(of: NSString.self, forKey: "buildNumber") as String?
			
			guard let name = coder.decodeObject(of: NSString.self, forKey: "name") as String?,
				  let bundleIdentifier = coder.decodeObject(of: NSString.self, forKey: "bundleIdentifier") as String?,
				  let fileURL = coder.decodeObject(of: NSURL.self, forKey: "fileURL") as URL?,
				  let rawSource = coder.decodeObject(of: NSString.self, forKey: "source") as String?, let source = Source(rawValue: rawSource) else { return nil }
			
			self.init(version: Version(versionNumber: versionNumber, buildNumber: buildNumber), name: name, bundleIdentifier: bundleIdentifier, fileURL: fileURL, source: source)
		}
		
		func encode(with coder: NSCoder) {
			coder.encode(self.version.versionNumber, forKey: "versionNumber")
			coder.encode(self.version.buildNumber, forKey: "buildNumber")
			coder.encode(self.name, forKey: "name")
			coder.encode(self.bundleIdentifier, forKey: "bundleIdentifier")
			coder.encode(self.fileURL, forKey: "fileURL")
			coder.encode(self.source.rawValue, forKey: "source")
		}
	}
	
}

extension App.Bundle: Equatable {
    /// Compares two apps on equality
    static func ==(lhs: App.Bundle, rhs: App.Bundle) -> Bool {
        return lhs.fileURL == rhs.fileURL
    }
}

extension App.Bundle: Hashable {
	func hash(into hasher: inout Hasher) {
		hasher.combine(self.identifier)
	}
}

extension App.Bundle: CustomDebugStringConvertible {
	var debugDescription: String {
		return "\(name), \(version)"
	}
}

