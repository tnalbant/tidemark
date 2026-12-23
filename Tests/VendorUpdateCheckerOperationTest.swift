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

// MARK: - Untrusted Bundle Values

extension VendorUpdateCheckerOperationTest {

	func testRejectsUpdateServersOnThisMacOrTheLocalNetwork() {
		for address in ["https://localhost/api", "https://127.0.0.1/api", "https://192.168.1.10/api", "https://[::1]/api", "https://printer.local/api", "https://nas.lan/api", "https://intranet/api"] {
			XCTAssertNil(VSCodeProduct.validatedHTTPSURL(address), address)
		}
		XCTAssertNotNil(VSCodeProduct.validatedHTTPSURL("https://update.code.visualstudio.com"))
		XCTAssertNotNil(VSCodeProduct.validatedHTTPSURL("https://api2.cursor.sh/updates"))
	}

	func testRejectsElectronChannelThatChangesThePath() throws {
		let appURL = try makeAppBundle(resources: [
			"app-update.yml": """
			provider: generic
			url: 'https://updates.example.test/app/'
			channel: ../../other
			"""
		])
		XCTAssertNil(VendorUpdateSource(appURL: appURL))
	}

	func testRejectsGitHubOwnerOrRepoThatChangesTheAddress() throws {
		for (owner, repo) in [("standardnotes", "app?x=1"), ("../evil", "app"), ("owner", "repo#frag"), ("owner/other", "repo")] {
			let appURL = try makeAppBundle(resources: [
				"app-update.yml": """
				owner: \(owner)
				repo: \(repo)
				provider: github
				"""
			])
			XCTAssertNil(VendorUpdateSource(appURL: appURL), "\(owner)/\(repo)")
		}
	}

	func testRejectsProductQualityThatChangesThePath() throws {
		let appURL = try makeAppBundle(resources: [
			"app/product.json": """
			{"updateUrl": "https://update.code.visualstudio.com", "quality": "../stable", "version": "1.0.0", "commit": "0123456789abcdef", "nameShort": "Code"}
			"""
		])
		XCTAssertNil(VendorUpdateSource(appURL: appURL))
	}

	func testSparkleFeedMustBeAWebAddress() throws {
		func bundle(feed: String) throws -> Bundle {
			let appURL = FileManager.default.temporaryDirectory.appendingPathComponent("TidemarkFeedTest-\(UUID().uuidString).app")
			let contents = appURL.appendingPathComponent("Contents")
			try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
			addTeardownBlock { try? FileManager.default.removeItem(at: appURL) }
			let info: [String: Any] = ["CFBundleIdentifier": "test.feed.\(UUID().uuidString)", "CFBundlePackageType": "APPL", "SUFeedURL": feed]
			try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
			return try XCTUnwrap(Bundle(url: appURL))
		}

		XCTAssertEqual(Sparke.feedURL(from: try bundle(feed: "https://example.test/appcast.xml"))?.absoluteString, "https://example.test/appcast.xml")
		XCTAssertNotNil(Sparke.feedURL(from: try bundle(feed: "http://example.test/appcast.xml")), "Plain HTTP stays visible as a failed check")
		XCTAssertNil(Sparke.feedURL(from: try bundle(feed: "file:///etc/passwd")))
		XCTAssertNil(Sparke.feedURL(from: try bundle(feed: "ftp://example.test/appcast.xml")))
	}

}

// MARK: - Release Notes Sanitizing

final class ReleaseNotesSanitizerTest: XCTestCase {

	func testRemovesEverythingThatLoadsRemoteContentExceptSecureImages() {
		let html = """
		<h2>New</h2><p style="background:url(https://track.example.test/a.png)">Faster <b>scans</b>.</p>
		<IMG SRC=http://track.example.test/b.gif><img src="file:///etc/c.png"><img srcset="https://track.example.test/s.png 2x">
		<link rel="stylesheet" href="https://track.example.test/s.css">
		<script>fetch('https://track.example.test')</script>
		<iframe src="https://track.example.test/frame"></iframe>
		<style>@import url(https://track.example.test/i.css);</style>
		<table background="https://track.example.test/bg.png"><tr><td>Cell</td></tr></table>
		<picture><source srcset="https://track.example.test/p.webp"></picture>
		<img class="shot" src="https://cdn.example.test/shot.png?w=1&amp;h=2" onerror="x()" width="400">
		<a href="https://example.test/notes">Full notes</a>
		"""

		let sanitized = ReleaseNotesSanitizer.sanitizedHTML(html)

		XCTAssertFalse(sanitized.contains("track.example.test"), sanitized)
		XCTAssertFalse(sanitized.contains("file:"), sanitized)
		XCTAssertTrue(sanitized.contains("<img src=\"https://cdn.example.test/shot.png?w=1&amp;h=2\">"), sanitized)
		XCTAssertFalse(sanitized.contains("onerror"), sanitized)
		XCTAssertTrue(sanitized.contains("Faster <b>scans</b>."))
		XCTAssertTrue(sanitized.contains("<a href=\"https://example.test/notes\">Full notes</a>"))
		XCTAssertTrue(sanitized.contains("Cell"))
	}

	func testResolvesRelativeImagesOnlyAgainstASecurePage() {
		let html = "<p>Shot</p><img src=\"images/shot.png\">"
		XCTAssertTrue(ReleaseNotesSanitizer.sanitizedHTML(html, baseURL: URL(string: "https://example.test/notes/")).contains("<img src=\"https://example.test/notes/images/shot.png\">"))
		XCTAssertFalse(ReleaseNotesSanitizer.sanitizedHTML(html).contains("<img"), "A relative image without a page address is dropped")
		XCTAssertFalse(ReleaseNotesSanitizer.sanitizedHTML(html, baseURL: URL(string: "http://example.test/")).contains("<img"))
	}

	func testKeptImageCannotBeMovedIntoAnotherAttribute() {
		// An image hidden inside an attribute that is removed must not shift other images.
		let html = "<p style=\"<img src='https://a.example.test/1.png'>\">x</p><img src=\"https://b.example.test/2.png\">\u{E000}0\u{E001}"
		let sanitized = ReleaseNotesSanitizer.sanitizedHTML(html)
		XCTAssertTrue(sanitized.contains("https://b.example.test/2.png"), sanitized)
		XCTAssertFalse(sanitized.contains("\u{E000}"), sanitized)
		XCTAssertEqual(sanitized.components(separatedBy: "<img").count - 1, sanitized.contains("a.example.test") ? 2 : 1)
	}

	func testKeepsPlainText() {
		let text = "Version 2.0\n- Fixed a crash\n- Images now load faster"
		XCTAssertEqual(ReleaseNotesSanitizer.sanitizedHTML(text), text)
		XCTAssertEqual(ReleaseNotesSanitizer.sanitizedHTML("<a href=\"https://example.test/1\">x64</a><a href=\"https://example.test/2\">Arm64</a> <a href=\"https://example.test/3\">Snap</a><abbr>x</abbr>"), "<a href=\"https://example.test/1\">x64</a> · <a href=\"https://example.test/2\">Arm64</a> <a href=\"https://example.test/3\">Snap</a><abbr>x</abbr>", "Links that touch are kept apart")
	}

	func testOnlyWebAndMailLinksStayClickable() {
		XCTAssertTrue(ReleaseNotesSanitizer.isAllowedLink(URL(string: "https://example.test")!))
		XCTAssertTrue(ReleaseNotesSanitizer.isAllowedLink("http://example.test"))
		XCTAssertTrue(ReleaseNotesSanitizer.isAllowedLink("mailto:dev@example.test"))
		for link in ["file:///Applications/Calculator.app", "ssh://example.test", "vnc://example.test", "x-apple.systempreferences:", "javascript:alert(1)", "relative/path"] {
			XCTAssertFalse(ReleaseNotesSanitizer.isAllowedLink(link), link)
		}

		let string = NSMutableAttributedString(string: "web file")
		string.addAttribute(.link, value: URL(string: "https://example.test")!, range: NSRange(location: 0, length: 3))
		string.addAttribute(.link, value: URL(string: "file:///etc/hosts")!, range: NSRange(location: 4, length: 4))
		ReleaseNotesSanitizer.removeDisallowedLinks(from: string)

		XCTAssertNotNil(string.attribute(.link, at: 0, effectiveRange: nil))
		XCTAssertNil(string.attribute(.link, at: 5, effectiveRange: nil))
		XCTAssertEqual(string.string, "web file")
	}

	func testRenderedNotesMakeNoInsecureRequests() throws {
		// End to end: the HTML importer gets no insecure element that could fetch anything.
		let html = "<p>Hi</p><img src=\"http://track.example.test/p.gif\"><img src=\"file:///etc/p.gif\">"
		let data = try XCTUnwrap(ReleaseNotesSanitizer.sanitizedHTML(html).data(using: .utf16))
		let string = try XCTUnwrap(NSAttributedString(html: data, documentAttributes: nil))
		var attachments = 0
		string.enumerateAttribute(.attachment, in: NSRange(location: 0, length: string.length)) { value, _, _ in
			if value != nil { attachments += 1 }
		}
		XCTAssertEqual(attachments, 0)
		XCTAssertTrue(string.string.contains("Hi"))
	}

}

final class ReleaseNotesPageTest: XCTestCase {

	func testWholePageKeepsOnlyTheInnermostMainContent() {
		let html = """
		<html><body><header class="site">Site menu</header>
		<main id="page"><nav>1.149 1.148 1.147</nav>
		<main class="docs"><h1>Version 1.149</h1><nav id="toc">On this page</nav><p>Faster scans.</p></main>
		<aside>On page</aside></main>
		<footer><div class="cookies">We use optional cookies</div></footer></body></html>
		"""
		let content = ReleaseNotesPage.mainContent(of: html)
		XCTAssertTrue(content.contains("Version 1.149"))
		XCTAssertTrue(content.contains("Faster scans."))
		for chrome in ["Site menu", "1.148", "On this page", "On page", "cookies"] {
			XCTAssertFalse(content.contains(chrome), chrome)
		}
	}

	func testPageWithoutMainFallsBackToArticleThenBody() {
		XCTAssertEqual(ReleaseNotesPage.mainContent(of: "<body><nav>Menu</nav><article><p>Notes</p></article></body>"), "<p>Notes</p>")
		XCTAssertEqual(ReleaseNotesPage.mainContent(of: "<body><nav>Menu</nav><p>Notes</p></body>"), "<p>Notes</p>")
	}

	func testSimilarTagNamesAreNotMistakenForMain() {
		XCTAssertEqual(ReleaseNotesPage.mainContent(of: "<body><mainframe>x</mainframe><main><p>Notes</p></main></body>"), "<p>Notes</p>")
	}

	func testFragmentsAreLeftAlone() {
		let fragment = "<h2>New</h2><header>Kept</header><p>Notes</p>"
		XCTAssertEqual(ReleaseNotesPage.mainContent(of: fragment), fragment)
	}

}
