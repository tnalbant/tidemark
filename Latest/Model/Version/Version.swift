//
//  Version.swift
//  Latest
//
//  Created by Max Langer on 01.11.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import Foundation

/**
 A Version represents a single version of an app. It contains both the version number and the build number to uniquely
 identify an app (in theory).
 Comparisons of versions results in an actual comparison. I.E. 1.4.2 > 1.3.5
 Also, if the two versions are the same, or the strings are not parsable, the build numbers get compared.
 This class is very much work in progress and needs some deep thoughts on edge cases and a more clever implementation
 */
struct Version : Hashable, Comparable {
	
	/// The version number itself
	let versionNumber : String?
	
	/// The build number itself
	let buildNumber : String?
	
	/// Flag whether both version number and build number are unavailable
	var isEmpty: Bool {
		let versionNumberComponents = versionNumber?.components().compactMap({ $0.plainComponent }).joined()
		let buildNumberComponents = buildNumber?.components().compactMap({ $0.plainComponent }).joined()
		
		return (versionNumberComponents?.isEmpty ?? true && buildNumberComponents?.isEmpty ?? true)
	}
	
	
	// MARK: - Comparisons
	
	static func ==(lhs: Version, rhs: Version) -> Bool {
		compare(lhs, rhs) == .equal
	}
	
	static func <(lhs: Version, rhs: Version) -> Bool {
		compare(lhs, rhs) == .older
	}
	
	static func >(lhs: Version, rhs: Version) -> Bool {
		compare(lhs, rhs) == .newer
	}
	
	
	// MARK: - Hashing
	
	/// Equal versions must hash equally. `==` compares parsed segments ("1.2" equals "1.2.0") and, depending on
	/// which numbers both sides provide, compares either the build numbers or the version numbers. Two versions can
	/// therefore be equal while differing in every raw string (for example ("1.0", "5") and ("2.0", "5"), or
	/// ("1.0", "5") and ("1.0.0", nil)), so no value derived from the strings is safe to hash. Hashing nothing keeps
	/// the contract; `Version` is not used as a dictionary or set key where bucket distribution would matter.
	func hash(into hasher: inout Hasher) {
		hasher.combine(0 as UInt8)
	}
	
	
	// MARK: - Private
	
	/// An enum describing the result of an comparison.
	private enum CheckingResult {
		case older, newer, equal, undefined
	}
	
	/// Performs the actual check. This version checker is adopted by the Sparkle Framework and slightly adapted.
	private static func compare(_ lhs: Version, _ rhs: Version) -> CheckingResult {
		var v1 : String?
		var v2 : String?
		
		// Only allow build number checks if build- and version number actually differ
		let allowBuildNumberCheck = lhs.buildNumber != lhs.versionNumber
		if allowBuildNumberCheck, let b1 = lhs.buildNumber, let b2 = rhs.buildNumber {
			v1 = b1
			v2 = b2
		} else {
			v1 = lhs.versionNumber
			v2 = rhs.versionNumber
		}
		
		guard let c1 = v1?.components(), let c2 = v2?.components() else {
			return .undefined
		}
		
		let count1 = c1.count
		let count2 = c2.count
		for i in 0..<min(count1, count2) {
			guard case .component(let component1) = c1[i], case .component(let component2) = c2[i] else { continue }
			
			let atomsCount1 = component1.count
			let atomsCount2 = component2.count
			for i in 0..<min(atomsCount1, atomsCount2) {
				let component1 = component1[i]
				let component2 = component2[i]
				
				// Compare numbers
				if case .number(let value1) = component1, case .number(let value2) = component2 {
					if value1 > value2 {
						return .newer // Think "1.3" vs "1.2"
					} else if value2 > value1 {
						return .older // Think "1.2" vs "1.3"
					}
				}
				
				// Compare letters
				else if case .string(let value1) = component1, case .string(let value2) = component2 {
					switch value1.compare(value2) {
					case .orderedAscending:
						return .older // Think "1.2A" vs "1.2B"
					case .orderedDescending:
						return .newer // Think "1.2B" vs "1.2A"
					default: ()
					}
				}
				
				
				// Not the same type? Now we have to do some validity checking
				else if case .string(_) = component1 {
					return .older // Think "1.2A" vs "1.2.2"
				}
				
				else if case .string(_) = component2 {
					return .newer // Think "1.2.3" vs "1.2A"
				}
				
				
				// One is a number and the other is a period. The period is invalid
				else if case .number(_) = component1 {
					return .older // Think "1.2.." vs "1.2.0"
				}
				
				else if case .number(_) = component2 {
					return .newer // Think "1.2.3" vs "1.2.."
				}
			}
			
			// One side goes on, which only matters if it names a version before the release.
			if atomsCount1 != atomsCount2 {
				let l = atomsCount1 > atomsCount2
				if isPrerelease((l ? component1 : component2)[min(atomsCount1, atomsCount2)...]) {
					return l ? .older : .newer // Think "2.0b1" vs "2.0"
				}
			}
		}
		
		// The versions are equal up to the point where they both still have parts
		// Lets check to see if one is larger than the other
		if count1 != count2 {
			let l = count1 > count2
			var isRevision = false
			for segment in (l ? c1 : c2)[min(count1, count2)...] {
				switch segment {
				case .separator(let characters):
					isRevision = characters.contains { "-+(".contains($0) }
					
				case .component(let atoms):
					switch atoms.first {
					case .number(_) where isRevision:
						return .equal // A revision or build only one side has says nothing. Think "1.2" vs "1.2-5" or "1.2 (5)"
						
					case .number(let number):
						if number != 0 {
							return l ? .newer : .older // Think "1.2" vs "1.2.2" or "1.2.0.1"
						}
						if isPrerelease(atoms.dropFirst()) {
							return l ? .older : .newer // Think "1.2" vs "1.2.0b1"
						}
						// Think "1.2" vs "1.2.0"
						
					case .string(_):
						return l ? .older : .newer // Think "1.2" vs "1.2A"
						
					case nil:
						break // Think "1.2" vs "1.2."
					}
				}
			}
		}
		
		return .equal // Think "1.2" vs "1.2"
	}
	
	/// Whether the atoms following a number mark a version before the release, like the "b1" of "2.0b1".
	private static func isPrerelease(_ atoms: ArraySlice<Segment.Atom>) -> Bool {
		guard case .string(let value) = atoms.first else { return false }
		let tag = value.lowercased()
		if ["alpha", "beta", "rc", "pre", "preview", "dev"].contains(tag) { return true }
		
		// A single letter can mean anything. With a small number behind it, it is a stage and not a build number.
		if ["a", "b", "d"].contains(tag), case .number(let number) = atoms.dropFirst().first { return number < 100 }
		return false
	}
}

extension Version: CustomDebugStringConvertible {
	var debugDescription: String {
		return "Version: \(versionNumber ?? "None"), Build: \(buildNumber ?? "None")"
	}
}

/// An extension helping the version checking
fileprivate extension String {
	
	/**
	 Returns the components of an version number.
	 Components are grouped by Character type, so "12.3" returns [("12", .number), (".", .separator), ("3", .number)]
	 */
	func components() -> [Version.Segment] {
		var components = [Version.Segment]()
		var currentAtoms = [Version.Segment.Atom]()
		
		var scalars = self.unicodeScalars[...]
		func take(while condition: (Unicode.Scalar) -> Bool) -> Substring.UnicodeScalarView {
			let run = scalars.prefix(while: condition)
			scalars = scalars[run.endIndex...]
			return run
		}
		
		while let scalar = scalars.first {
			// Whitespace only ends the current run
			if CharacterSet.whitespacesAndNewlines.contains(scalar) {
				scalars = scalars.dropFirst()
			}
			
			// Numbers. A leading minus is a separator, as in "2024-02-01", and never a sign.
			else if scalar.decimalDigit != nil {
				let number = take(while: { $0.decimalDigit != nil }).reduce(0) { value, scalar in
					let (product, overflow) = value.multipliedReportingOverflow(by: 10)
					let (sum, sumOverflow) = product.addingReportingOverflow(scalar.decimalDigit ?? 0)
					return overflow || sumOverflow ? .max : sum
				}
				currentAtoms.append(.number(value: number))
			}
			
			// Separators
			else if CharacterSet.separators.contains(scalar) {
				components.append(.component(atoms: currentAtoms))
				components.append(.separator(character: String(take(while: { CharacterSet.separators.contains($0) }))))
				currentAtoms.removeAll()
			}
			
			// Anything else
			else {
				currentAtoms.append(.string(value: String(take(while: { $0.decimalDigit == nil && !CharacterSet.separators.contains($0) }))))
			}
		}
		
		if !currentAtoms.isEmpty {
			components.append(.component(atoms: currentAtoms))
		}
		
		return components
	}
}

fileprivate extension Unicode.Scalar {
	
	/// The value of a decimal digit in any numeral system.
	var decimalDigit: Int? {
		guard self.properties.numericType == .decimal else { return nil }
		return self.properties.numericValue.map { Int($0) }
	}
	
}

fileprivate extension CharacterSet {
	
	/// Contains all delimiters used by a version string
	static let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(CharacterSet(charactersIn: "+"))
	
}

// Defining the type of a character
fileprivate extension Version {
	enum Segment: Equatable {
		
		enum Atom: Equatable {
			case number(value: Int) // 0..9
			case string(value: String) // Everything else
			
			func isSameType(_ other: Atom) -> Bool {
				switch (self, other) {
				case (.number(_), .number(_)),
					(.string(_), .string(_)):
					return true
				default:
					return false
				}
			}
		}
		
		case separator(character: String) // Newlines, punctuation..
		case component(atoms: [Atom]) // [123, A]
		
		var plainComponent: String? {
			guard case .component(let atoms) = self else {
				return nil
			}
			
			return atoms.map { atom in
				switch atom {
				case .number(let value):
					return "\(value)"
				case .string(let value):
					return value
				}
			}.joined()
		}
		
		func isSameType(_ other: Segment) -> Bool {
			switch (self, other) {
			case (.separator, .separator),
				(.component(_), .component(_)):
				return true
			default:
				return false
			}
		}
		
	}
	
}

extension Array where Element == Version.Segment {
	func joined() -> String? {
		let string = self.map { segment in
			switch segment {
			case .separator(let character):
				character
			case .component(_):
				segment.plainComponent!
			}
		}.joined()
		
		return string.isEmpty ? nil : string
	}
}


// MARK: - Version Sanitization

extension Version {
	
	func sanitize(with appVersion: Version) -> Version {
		// The last component of the version number is actually the build number. (Can only be detected for equal build numbers. Avoids false positives)
		// App: 1.2 (40)
		// Remote: 1.2.40
		if buildNumber == nil, var components = versionNumber?.components(), let lastRemoteComponent = components.last?.plainComponent, lastRemoteComponent == appVersion.buildNumber,
		   Self.isBuildNumber(lastRemoteComponent, attachedTo: components, of: appVersion) {
			// Remove build number segment from version number and store it separately.
			let buildNumber = components.removeLast()
			
			// Remove separator as well.
			if !components.isEmpty {
				components.removeLast()
			}
			
			return Version(versionNumber: components.joined(), buildNumber: buildNumber.plainComponent)
		}
		
		// The entire version number equals the app versions build number. We assume version number by default, but that may not be the case.
		if let versionNumber, versionNumber == appVersion.buildNumber {
			// Switch to build number.
			return Version(versionNumber: nil, buildNumber: versionNumber)
		}

		//
		if appVersion.buildNumber == appVersion.versionNumber, var components = versionNumber?.components(), components.last?.plainComponent != nil, components.count == 7 {
			components.removeLast()
			components.removeLast()
			
			if components.joined() == appVersion.buildNumber {
				return Version(versionNumber: components.joined(), buildNumber: buildNumber)
			}
		}
		
		// Nothing changed
		return self
	}
	
	/// Whether the last component of a remote version is the build number of the app, rather than a part of the version that just looks the same.
	private static func isBuildNumber(_ build: String, attachedTo components: [Segment], of appVersion: Version) -> Bool {
		// Nobody arrives at the same long number by accident.
		if build.count >= 3 { return true }
		
		// Every app starts with the build "1" (or "0"), so "1.0.1" is a new version of "1.0 (1)".
		if build == "0" || build == "1" { return false }
		
		// Short numbers have to follow exactly the version of the app: "1.2.40" is "1.2 (40)", but "1.3.40" is not.
		let remote = components.dropLast(2)
		guard let app = appVersion.versionNumber?.components(), remote.count >= app.count else { return false }
		return Version(versionNumber: Array(remote).joined(), buildNumber: nil) == Version(versionNumber: appVersion.versionNumber, buildNumber: nil)
	}
	
	/// Prepares the version of a Homebrew cask for the comparison with the installed app.
	///
	/// Casks have a second part, as in "1.2.3,456". It can be the build number of the app, but just as well a commit or
	/// a number of the download. It only counts when it looks like the build number of the app.
	func resolvingCaskVersion(for appVersion: Version) -> Version {
		guard let versionNumber, let buildNumber, buildNumber != appVersion.buildNumber else { return self }
		
		// The app has both parts in its version number, as in "1.2.3-456".
		if let appNumber = appVersion.versionNumber, appNumber.contains(where: { $0 == "-" || $0 == "," }) {
			let combined = "\(versionNumber)-\(buildNumber)"
			// Only the first two parts of the cask version are known, the app may name more of them.
			return Version(versionNumber: appNumber.replacingOccurrences(of: ",", with: "-").hasPrefix(combined + "-") ? appNumber : combined, buildNumber: nil)
		}
		
		let number = Version(versionNumber: versionNumber, buildNumber: nil)
		if number == Version(versionNumber: appVersion.versionNumber, buildNumber: nil), Self.areComparableBuildNumbers(buildNumber, appVersion.buildNumber) {
			return self
		}
		return number
	}
	
	/// Whether two build numbers seem to count the same thing: only numbers, equally many of them, and of similar size.
	private static func areComparableBuildNumbers(_ lhs: String, _ rhs: String?) -> Bool {
		guard let rhs else { return false }
		let left = lhs.split(separator: ".", omittingEmptySubsequences: false)
		let right = rhs.split(separator: ".", omittingEmptySubsequences: false)
		guard left.count == right.count, (left + right).allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return false }
		return abs(left[0].count - right[0].count) <= 1
	}
	
	/// Whether the version contains a number at all. Some casks only say "latest".
	var hasNumber: Bool {
		[self.versionNumber, self.buildNumber].contains { $0?.contains(where: \.isNumber) == true }
	}
	
}


// MARK: -

extension OperatingSystemVersion {
	
	init(string: String) throws {
		let components = string.components().flatMap({ component in
			switch component {
			case .component(let atoms):
				return atoms.compactMap { atom in
					switch atom {
					case .number(let value):
						return value
					default:
						return nil
					}
				}
			default:
				return []
			}
		})
		guard !components.isEmpty else { throw OperatingSystemVersionError.parsingError(version: string) }
		
		let major = components[0]
		let minor = components.count > 1 ? components[1] : 0
		let patch = components.count > 2 ? components[2] : 0
		self.init(majorVersion: major, minorVersion: minor, patchVersion: patch)
	}
	
	enum OperatingSystemVersionError: Error {
		case parsingError(version: String)
	}
	
}



extension Version {

	/// Whether two version numbers use different schemes, e.g. a release year instead of a version.
	static func schemesAreIncompatible(installed: Version, remote: Version) -> Bool {
		guard let installedNumber = installed.leadingNumber,
			  let remoteNumber = remote.leadingNumber else {
			return false
		}

		let isYear = { (value: Int) in (2000...2100).contains(value) }
		return isYear(remoteNumber) != isYear(installedNumber)
	}

	/// The first number of the version string, e.g. `8` for `8.5.9307`.
	private var leadingNumber: Int? {
		guard let string = versionNumber, let first = string.split(separator: ".").first else { return nil }
		return Int(first)
	}

}
