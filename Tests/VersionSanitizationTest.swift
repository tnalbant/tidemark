//
//  VersionTest.swift
//  Latest Tests
//
//  Created by Max Langer on 14.11.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import XCTest
@testable import Latest

class VersionSanitizationTest: XCTestCase {

	func testNoSanitization() {
		let appVersion = Version(versionNumber: "1.2", buildNumber: "40")
		let remoteVersion = Version(versionNumber: "3.2", buildNumber: "ABC")

		XCTAssertEqual(remoteVersion.sanitize(with: appVersion), remoteVersion)
	}
	
	func testBuildNumberAttachedToVersionNumber() {
		let appVersion = Version(versionNumber: "1.2", buildNumber: "40")
		let remoteVersion = Version(versionNumber: "1.2.40", buildNumber: nil)
		
		XCTAssertEqual(remoteVersion.sanitize(with: appVersion), Version(versionNumber: "1.2", buildNumber: "40"))
	}
	
	func testVersionNumberReplacedByBuildNumber() {
		var appVersion = Version(versionNumber: "1.2", buildNumber: "40")
		var remoteVersion = Version(versionNumber: "40", buildNumber: nil)
		XCTAssertEqual(remoteVersion.sanitize(with: appVersion), Version(versionNumber: nil, buildNumber: "40"))

		appVersion = Version(versionNumber: "1.2", buildNumber: "40")
		remoteVersion = Version(versionNumber: "40", buildNumber: "some")
		XCTAssertEqual(remoteVersion.sanitize(with: appVersion), Version(versionNumber: nil, buildNumber: "40"))
		
		appVersion = Version(versionNumber: "1.2", buildNumber: "1.2.40")
		remoteVersion = Version(versionNumber: "1.2.40", buildNumber: nil)
		XCTAssertEqual(remoteVersion.sanitize(with: appVersion), Version(versionNumber: nil, buildNumber: "1.2.40"))
	}
	
	func testRemovingVersionNumberPostfix() {
		// Nothing should happen for 3 segments
		var appVersion = Version(versionNumber: "1.2", buildNumber: "1.2")
		var remoteVersion = Version(versionNumber: "1.2.3", buildNumber: "abc")
		XCTAssertEqual(remoteVersion.sanitize(with: appVersion), remoteVersion)
		
		//  Keep fourth segment if build number is different
		appVersion = Version(versionNumber: "1.2.3", buildNumber: "40")
		remoteVersion = Version(versionNumber: "1.2.3.4", buildNumber: "abc")
		XCTAssertEqual(remoteVersion.sanitize(with: appVersion), remoteVersion)

		//  Remove fourth segment, if first 3 match and build and version number are identical
		appVersion = Version(versionNumber: "1.2.3", buildNumber: "1.2.3")
		remoteVersion = Version(versionNumber: "1.2.3.4", buildNumber: "abc")
		XCTAssertEqual(remoteVersion.sanitize(with: appVersion), Version(versionNumber: "1.2.3", buildNumber: "abc"))
	}

	/// The last part of a new version can equal the build number of the installed app by accident.
	func testNewVersionIsNotMistakenForTheBuildNumber() {
		func updateAvailable(_ number: String, _ build: String, _ remote: String) -> Bool {
			let app = Version(versionNumber: number, buildNumber: build)
			return app < Version(versionNumber: remote, buildNumber: nil).sanitize(with: app)
		}
		XCTAssertTrue(updateAvailable("1.0.0", "1", "1.0.1"))
		XCTAssertTrue(updateAvailable("1.0", "1", "1.0.1"))
		XCTAssertTrue(updateAvailable("1.0.0", "2", "1.0.2"))
		XCTAssertTrue(updateAvailable("5.1", "0", "5.2.0"))
		XCTAssertTrue(updateAvailable("1.2", "40", "1.3.40"))
		XCTAssertFalse(updateAvailable("1.2", "40", "1.2.40"))
		XCTAssertFalse(updateAvailable("1.2", "40", "1.2.0.40"))
		XCTAssertFalse(updateAvailable("1.2", "5821", "2023.1.5821"), "The same long build number is the same build")
	}

	/// The part of a cask version after the comma is not always the build number of the app.
	func testCaskVersions() {
		func updateAvailable(_ number: String, _ build: String, _ cask: String) -> Bool {
			let app = Version(versionNumber: VersionParser.parse(versionNumber: number), buildNumber: VersionParser.parse(buildNumber: build))
			return app < VersionParser.parse(combinedVersionNumber: cask).resolvingCaskVersion(for: app).sanitize(with: app)
		}
		// A commit or a download number
		XCTAssertTrue(updateAvailable("2.88.5", "2885", "2.89.0,9bf86f0a"))
		XCTAssertFalse(updateAvailable("2.89.0", "2890", "2.89.0,9bf86f0a"))
		XCTAssertFalse(updateAvailable("3.1.3", "3000", "3.1.3,24780926"))
		XCTAssertTrue(updateAvailable("3.1.3", "3000", "3.1.4,24780999"))
		XCTAssertTrue(updateAvailable("3.1.3", "99999999", "3.1.4,24780999"), "A new version counts, whatever the build")
		
		// A real build number
		XCTAssertTrue(updateAvailable("1.2.3", "456", "1.2.3,460"))
		XCTAssertFalse(updateAvailable("1.2.3", "460", "1.2.3,460"))
		XCTAssertFalse(updateAvailable("1.2.3", "461", "1.2.3,460"))
		XCTAssertFalse(updateAvailable("5.0", "50123", "5.0.1,50123"), "The same build is the same app")
		XCTAssertTrue(updateAvailable("2024.1", "IU-241.100", "2024.1.1,241.200"))
		
		// Both parts are in the version number of the app
		XCTAssertTrue(updateAvailable("1.0-1", "7", "1.0-2"))
		XCTAssertFalse(updateAvailable("1.0-2", "7", "1.0-2"))
		XCTAssertFalse(updateAvailable("1.0.0", "12", "1.0.0-beta.3"))
		XCTAssertFalse(updateAvailable("4.0.2-beta1-b96a8734", "7", "4.0.2-beta1-b96a8734"))
		XCTAssertTrue(updateAvailable("4.0.2-beta1-b96a8734", "7", "4.0.2-beta2-c1234567"))
		
		// Dates
		XCTAssertTrue(updateAvailable("2024-02-01", "1", "2024-03-01"))
		XCTAssertFalse(updateAvailable("2024-03-01", "1", "2024-03-01"))
		
		XCTAssertFalse(VersionParser.parse(combinedVersionNumber: "latest").hasNumber)
		XCTAssertTrue(VersionParser.parse(combinedVersionNumber: "1.2,345").hasNumber)
	}

}
