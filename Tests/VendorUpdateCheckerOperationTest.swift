//
//  VendorUpdateCheckerOperationTest.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class VendorUpdateCheckerOperationTest: XCTestCase {

	private func makeAppBundle(resources: [String: String]) throws -> URL {
		let appURL = FileManager.default.temporaryDirectory.appendingPathComponent("LatestVendorTest-\(UUID().uuidString).app")
		let resourcesURL = appURL.appendingPathComponent("Contents").appendingPathComponent("Resources")
		try FileManager.default.createDirectory(at: resourcesURL, withIntermediateDirectories: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: appURL) }

		for (path, contents) in resources {
			let fileURL = resourcesURL.appendingPathComponent(path)
			try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			try contents.write(to: fileURL, atomically: true, encoding: .utf8)
		}

		return appURL
	}

	private let cursorProduct = """
	{
		"nameShort": "Cursor",
		"applicationName": "cursor",
		"quality": "stable",
		"version": "3.30.14",
		"commit": "5f54c8173e5552412beb40702adac16275677fa0",
		"updateUrl": "https://api2.cursor.sh/updates",
		"releaseNotesUrl": "https://www.cursor.com/changelog"
	}
	"""

	// MARK: - Detection

	func testDetectsVSCodeStyleProduct() throws {
		let appURL = try makeAppBundle(resources: ["app/product.json": cursorProduct])
		XCTAssertTrue(VendorUpdateCheckerOperation.canPerformUpdateCheck(forAppAt: appURL))
	}

	func testDetectsElectronAppUpdateFeed() throws {
		let appURL = try makeAppBundle(resources: [
			"app-update.yml": "provider: generic\nurl: https://artifacts.bitwarden.com/desktop\n"
		])
		XCTAssertTrue(VendorUpdateCheckerOperation.canPerformUpdateCheck(forAppAt: appURL))
	}

	func testIgnoresAppsWithoutAnUpdateFeed() throws {
		let appURL = try makeAppBundle(resources: ["app/product.json": "{\"nameShort\":\"Test\"}"])
		XCTAssertFalse(VendorUpdateCheckerOperation.canPerformUpdateCheck(forAppAt: appURL))
	}

	func testIgnoresVSCodeProductWithPlaceholderUpdateURL() throws {
		let product = """
		{
			"nameShort": "Antigravity IDE",
			"quality": "stable",
			"version": "1.107.0",
			"commit": "8dc5315afe097a21a6cb38dda76edc0835dfabfa",
			"updateUrl": "https://example.com"
		}
		"""
		let appURL = try makeAppBundle(resources: ["app/product.json": product])
		XCTAssertFalse(VendorUpdateCheckerOperation.canPerformUpdateCheck(forAppAt: appURL))
	}

	// MARK: - Feed Addresses

	func testBuildsCursorStyleUpdateURL() throws {
		let appURL = try makeAppBundle(resources: ["app/product.json": cursorProduct])
		guard case .vsCode(let product)? = VendorUpdateSource(appURL: appURL) else {
			return XCTFail("Expected a VS Code style product")
		}

		let urls = product.updateURLs(installedVersion: "3.30.14", platform: "darwin-arm64")
		XCTAssertTrue(urls.contains {
			$0.absoluteString == "https://api2.cursor.sh/updates/api/update/darwin-arm64/cursor/3.30.14/0.0.0/stable"
		})
	}

	func testPreservesGenericCursorChangelogAsReleaseNotes() throws {
		let appURL = try makeAppBundle(resources: ["app/product.json": cursorProduct])
		guard case .vsCode(let product)? = VendorUpdateSource(appURL: appURL) else {
			return XCTFail("Expected a VS Code style product")
		}

		XCTAssertEqual(product.releaseNotesURL?.absoluteString, "https://www.cursor.com/changelog")
	}

	func testPreservesGenericUpdatesIndexAsReleaseNotes() throws {
		let productJSON = cursorProduct.replacingOccurrences(
			of: "https://www.cursor.com/changelog",
			with: "https://code.visualstudio.com/updates/"
		)
		let appURL = try makeAppBundle(resources: ["app/product.json": productJSON])
		guard case .vsCode(let product)? = VendorUpdateSource(appURL: appURL) else {
			return XCTFail("Expected a VS Code style product")
		}

		XCTAssertEqual(product.releaseNotesURL?.absoluteString, "https://code.visualstudio.com/updates/")
	}

	func testPreservesVersionSpecificReleaseNotesURL() throws {
		let productJSON = cursorProduct.replacingOccurrences(
			of: "https://www.cursor.com/changelog",
			with: "https://cursor.com/changelog/3.32.10"
		)
		let appURL = try makeAppBundle(resources: ["app/product.json": productJSON])
		guard case .vsCode(let product)? = VendorUpdateSource(appURL: appURL) else {
			return XCTFail("Expected a VS Code style product")
		}

		XCTAssertEqual(product.releaseNotesURL?.absoluteString, "https://cursor.com/changelog/3.32.10")
	}

	func testRejectsUnsafeReleaseNotesURLSchemes() {
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("file:///etc/passwd"))
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("data:text/html,<h1>test</h1>"))
		XCTAssertNil(VSCodeProduct.validatedHTTPSURL("javascript:alert(1)"))
		XCTAssertNotNil(VSCodeProduct.validatedHTTPSURL("https://cursor.com/changelog"))
	}

	func testClassifiesGenericChangelogSeparatelyFromVersionPage() throws {
		XCTAssertTrue(ReleaseNotesProvider.isGenericChangelogURL(try XCTUnwrap(URL(string: "https://cursor.com/changelog"))))
		XCTAssertFalse(ReleaseNotesProvider.isGenericChangelogURL(try XCTUnwrap(URL(string: "https://cursor.com/changelog/3.32.10"))))
	}

	func testCursorChangelogUsesMainContentExtraction() throws {
		let url = try XCTUnwrap(URL(string: "https://www.cursor.com/changelog"))
		XCTAssertTrue(WebContentLoader.usesMainContentExtraction(for: url))
		XCTAssertNotNil(WebContentLoader.contentExtractionScript(for: url))
	}

	func testUnrelatedPagesKeepTheirOriginalContent() throws {
		let url = try XCTUnwrap(URL(string: "https://cursor.com/"))
		XCTAssertFalse(WebContentLoader.usesMainContentExtraction(for: url))
		XCTAssertNil(WebContentLoader.contentExtractionScript(for: url))
	}

	func testBuildsGenericElectronFeedURL() throws {
		let appURL = try makeAppBundle(resources: [
			"app-update.yml": """
			provider: generic
			url: https://artifacts.bitwarden.com/desktop
			updaterCacheDirName: bitwarden-updater
			"""
		])
		guard case .electron(let feed)? = VendorUpdateSource(appURL: appURL) else {
			return XCTFail("Expected an Electron feed")
		}

		XCTAssertEqual(feed.feedURL.absoluteString, "https://artifacts.bitwarden.com/desktop/latest-mac.yml")
	}

	func testBuildsChannelSpecificElectronFeedURL() throws {
		let appURL = try makeAppBundle(resources: [
			"app-update.yml": """
			provider: generic
			url: 'https://tvd-packages.tradingview.com/stable/latest/darwin/'
			channel: stable
			"""
		])
		guard case .electron(let feed)? = VendorUpdateSource(appURL: appURL) else {
			return XCTFail("Expected an Electron feed")
		}

		XCTAssertEqual(feed.feedURL.absoluteString, "https://tvd-packages.tradingview.com/stable/latest/darwin/stable-mac.yml")
	}

	func testBuildsGitHubElectronFeedURL() throws {
		let appURL = try makeAppBundle(resources: [
			"app-update.yml": """
			owner: standardnotes
			repo: app
			provider: github
			"""
		])
		guard case .electron(let feed)? = VendorUpdateSource(appURL: appURL) else {
			return XCTFail("Expected an Electron feed")
		}

		XCTAssertEqual(feed.feedURL.absoluteString, "https://github.com/standardnotes/app/releases/latest/download/latest-mac.yml")
	}

	// MARK: - Feed Parsing

	func testParsesElectronFeedVersion() {
		let feed = """
		version: 3.5.1
		path: ../../3.5.1/darwin/TradingView.zip
		releaseDate: '2026-11-17T10:36:09.295Z'
		"""

		guard let info = VendorUpdateCheckerOperation.electronUpdateInfo(from: Data(feed.utf8)) else {
			return XCTFail("Expected a version")
		}

		XCTAssertEqual(info.version.versionNumber, "3.5.1")
		XCTAssertNotNil(info.date)
		XCTAssertGreaterThan(info.version, Version(versionNumber: "3.4.1", buildNumber: nil))
	}

	func testParsesCursorStyleUpdateResponse() {
		let response = """
		{"url":"https://downloads.cursor.com/production/0925c4b8226c56947c43f0b555fb98e187a7e029/darwin/arm64/Cursor-darwin-arm64.zip","name":"3.32.10"}
		"""

		guard let info = VendorUpdateCheckerOperation.vsCodeUpdateInfo(from: Data(response.utf8)) else {
			return XCTFail("Expected a version")
		}

		XCTAssertEqual(info.version.versionNumber, "3.32.10")
		XCTAssertGreaterThan(info.version, Version(versionNumber: "3.30.14", buildNumber: nil))
	}

	func testParsesVSCodeUpdateResponse() {
		let response = """
		{"url":"https://example.com/VSCode.zip","name":"1.148.0","version":"661626d0e72f97806550790a98fb87116c9db825","productVersion":"1.148.0","timestamp":1795524073017}
		"""

		guard let info = VendorUpdateCheckerOperation.vsCodeUpdateInfo(from: Data(response.utf8)) else {
			return XCTFail("Expected a version")
		}

		XCTAssertEqual(info.version.versionNumber, "1.148.0")
		XCTAssertNotNil(info.date)
	}

	func testRejectsUpdateErrorResponse() {
		let response = """
		{"message":"Route not found","error":"Not Found","statusCode":404}
		"""

		XCTAssertNil(VendorUpdateCheckerOperation.vsCodeUpdateInfo(from: Data(response.utf8)))
	}

	// MARK: - App List

	func testVendorUpdateAppearsWhenLimitedSupportIsEnabled() {
		let defaults = UserDefaults.standard
		let keys = ["ShowUnsupportedUpdatesKey", "IncludeAppsWithLimitedSupportKey", "ShowInstalledUpdatesKey"]
		let previous = keys.map { defaults.object(forKey: $0) }
		addTeardownBlock {
			for (key, value) in zip(keys, previous) {
				if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
			}
		}

		AppListSettings.shared.includeUnsupportedApps = true
		AppListSettings.shared.includeAppsWithLimitedSupport = true
		AppListSettings.shared.showInstalledUpdates = true

		let bundle = App.Bundle(
			version: Version(versionNumber: "1.0", buildNumber: nil),
			name: "Vendor Test",
			bundleIdentifier: "com.example.vendortest",
			fileURL: URL(fileURLWithPath: "/Applications/Vendor Test.app"),
			source: .vendor
		)
		let update = App.Update(
			app: bundle,
			remoteVersion: Version(versionNumber: "2.0", buildNumber: nil),
			minimumOSVersion: nil,
			source: .vendor,
			date: nil,
			releaseNotes: nil,
			updateAction: .external(label: "Vendor Test", block: { _ in })
		)
		let app = App(bundle: bundle, update: .success(update), isIgnored: false)

		let snapshot = AppListSnapshot(withApps: [app], filterQuery: nil)
		XCTAssertTrue(snapshot.entries.contains {
			if case .app(let entry) = $0 {
				return entry.identifier == app.identifier
			}
			return false
		})
	}

}
