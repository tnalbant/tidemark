//
//  GitHubInstallTests.swift
//  LatestTests
//
//  Nothing here reaches the network or the real system: downloads are `file://` URLs, every app lives in a temporary
//  folder, and the update log, the backup store and the "trash" are temporary as well.
//

import XCTest
@testable import Latest

// MARK: - Picking the asset

final class GitHubAssetPickerTests: XCTestCase {

	private func asset(_ name: String, size: Int64 = 1_000_000, url: String? = nil) -> GitHubAsset {
		GitHubAsset(name: name, downloadURL: URL(string: url ?? "https://github.com/example/tool/releases/download/v2/\(name)")!, size: size)
	}

	private func pick(_ names: [String], machine: GitHubAssetPicker.Machine = .arm64) -> String? {
		// Each name is a different file, so each gets its own size.
		GitHubAssetPicker.pick(names.enumerated().map { asset($1, size: 1_000_000 + Int64($0)) }, machine: machine)?.name
	}

	func testAFormatThatIsNotAnArchiveOrImageIsDropped() {
		for name in ["Tool.pkg", "Tool.mpkg", "Tool.exe", "Tool.msi", "Tool.AppImage", "tool.deb", "tool.rpm", "tool.snap", "tool.apk",
					 "Tool-mac.zip.sha256", "Tool-mac.zip.sig", "Tool-mac.zip.asc", "Tool.dmg.blockmap", "latest-mac.yml", "info.json", "notes.txt"] {
			XCTAssertNil(pick([name]), name)
		}
	}

	func testEveryAcceptedFormatCanBePicked() {
		XCTAssertEqual(pick(["Tool.dmg"]), "Tool.dmg")
		XCTAssertEqual(pick(["Tool-mac.zip"]), "Tool-mac.zip")
		XCTAssertEqual(pick(["Tool-macos.tar.gz"]), "Tool-macos.tar.gz")
		XCTAssertEqual(pick(["Tool-macos.tgz"]), "Tool-macos.tgz")
		XCTAssertEqual(pick(["Tool-macos.tar.xz"]), "Tool-macos.tar.xz")
		XCTAssertEqual(pick(["Tool-macos.tar.bz2"]), "Tool-macos.tar.bz2")
		XCTAssertNil(pick(["Tool-macos.tar"]))
		XCTAssertNil(pick(["Tool-macos.7z"]))
	}

	func testOtherSystemsAreDropped() {
		for name in ["Tool-windows.zip", "Tool-win.dmg", "Tool-win32.zip", "Tool-win64-mac.zip", "Tool-linux-mac.zip", "Tool_ubuntu.dmg", "Tool-debian.dmg",
					 "Tool-fedora.dmg", "Tool-freebsd.dmg", "Tool-android.dmg", "Tool-ios.dmg"] {
			XCTAssertNil(pick([name]), name)
		}
		// "darwin" contains "win" but is a token of its own.
		XCTAssertEqual(pick(["Tool-darwin.zip"]), "Tool-darwin.zip")
	}

	func testAnArchiveNextToFilesForOtherSystemsMustNameTheMac() {
		XCTAssertNil(pick(["Tool.zip", "Tool-linux.tar.gz"]))
		XCTAssertNil(pick(["Tool-1.2.tar.gz", "Tool-setup.exe"]))
		XCTAssertNil(pick(["Tool.zip", "tool_1.2_amd64.deb"]))
		for token in ["mac", "macos", "osx", "darwin", "apple", "universal"] {
			XCTAssertEqual(pick(["Tool-\(token).zip", "Tool-windows.zip"]), "Tool-\(token).zip", token)
		}
		// A disk image is a Mac file by itself.
		XCTAssertEqual(pick(["Tool.dmg", "Tool-windows.zip"]), "Tool.dmg")
	}

	func testAnArchiveOfAMacOnlyReleaseNeedNotNameTheMac() {
		XCTAssertEqual(pick(["Tool.zip"]), "Tool.zip")
		XCTAssertEqual(pick(["Tool-1.2.tar.gz"]), "Tool-1.2.tar.gz")
		XCTAssertEqual(pick(["Tool_4.1.0.zip", "Tool_4.1.0.zip.sha256"]), "Tool_4.1.0.zip")
	}

	func testAnArchiveNamedAfterAnAppBundleIsAMacFile() {
		XCTAssertEqual(pick(["Tool.app.zip", "Tool-linux.tar.gz"]), "Tool.app.zip")
		XCTAssertEqual(pick(["Tool.app.tar.gz", "Tool-setup.exe"]), "Tool.app.tar.gz")
	}

	/// Release lists as real projects publish them.
	func testTypicalReleases() {
		// A disk image, archives per processor and one for both.
		XCTAssertEqual(pick(["Tool-arm.zip", "Tool-intel.zip", "Tool.dmg", "Tool.zip"], machine: .arm64), "Tool-arm.zip")
		XCTAssertEqual(pick(["Tool-arm.zip", "Tool-intel.zip", "Tool.dmg", "Tool.zip"], machine: .x86_64), "Tool-intel.zip")
		// Delta files and an installer package beside a disk image and an archive.
		XCTAssertEqual(pick(["Tool112-107.delta", "Tool2.0.5.dmg", "Tool2.0.5.pkg", "Tool2.0.5.zip"]), "Tool2.0.5.zip")
		// One archive and nothing else.
		XCTAssertEqual(pick(["Tool.app.zip"]), "Tool.app.zip")
		// The same archive under two names, recognized by its size.
		let duplicated = [asset("appcast.xml", size: 8_000), asset("Tool-macos.zip", size: 2_700_000), asset("Tool-v1.2-macos.zip", size: 2_700_000)]
		XCTAssertEqual(GitHubAssetPicker.pick(duplicated, machine: .arm64)?.name, "Tool-macos.zip")
		// A cross-platform release.
		XCTAssertEqual(pick(["Tool-1.0-arm64.dmg", "Tool-1.0-x64.dmg", "Tool-Setup-1.0.exe", "Tool-1.0.AppImage", "tool_1.0_amd64.deb"], machine: .arm64), "Tool-1.0-arm64.dmg")
	}

	func testArchitectureNamesAreRecognized() {
		for name in ["Tool-mac-arm.zip", "Tool-mac-arm64.zip", "Tool-mac-aarch64.zip", "Tool-mac-silicon.zip", "Tool-mac-applesilicon.zip"] {
			XCTAssertEqual(pick([name], machine: .arm64), name)
			XCTAssertNil(pick([name], machine: .x86_64), name)
		}
		for name in ["Tool-mac-x86.zip", "Tool-mac-x86_64.zip", "Tool-mac-x64.zip", "Tool-mac-amd64.zip", "Tool-mac-intel.zip"] {
			XCTAssertEqual(pick([name], machine: .x86_64), name)
			XCTAssertNil(pick([name], machine: .arm64), name)
		}
	}

	func testMatchingArchitectureBeatsUniversalBeatsUnnamed() {
		let names = ["Tool-mac.zip", "Tool-mac-universal.zip", "Tool-mac-arm64.zip", "Tool-mac-x64.zip"]
		XCTAssertEqual(pick(names, machine: .arm64), "Tool-mac-arm64.zip")
		XCTAssertEqual(pick(names, machine: .x86_64), "Tool-mac-x64.zip")
		XCTAssertEqual(pick(["Tool-mac.zip", "Tool-mac-universal.zip"]), "Tool-mac-universal.zip")
		XCTAssertEqual(pick(["Tool-mac.zip", "Tool-mac-x64.zip"], machine: .arm64), "Tool-mac.zip")
	}

	func testSameScoreIsDecidedByFormat() {
		XCTAssertEqual(pick(["Tool.dmg", "Tool-mac.zip"]), "Tool-mac.zip")
		XCTAssertEqual(pick(["Tool-mac.tar.gz", "Tool.dmg"]), "Tool.dmg")
		XCTAssertEqual(pick(["Tool-mac.tar.gz", "Tool-mac.zip", "Tool.dmg"]), "Tool-mac.zip")
	}

	func testTheSameFileUnderTwoNamesIsOneFile() {
		let same = [asset("Tool-v1.2-macos.zip", size: 500), asset("Tool-macos.zip", size: 500)]
		XCTAssertEqual(GitHubAssetPicker.pick(same, machine: .arm64)?.name, "Tool-macos.zip")
		let different = [asset("Tool-v1.2-macos.zip", size: 500), asset("Tool-macos.zip", size: 501)]
		XCTAssertNil(GitHubAssetPicker.pick(different, machine: .arm64))
		let unknownSize = [asset("Tool-a.dmg", size: 0), asset("Tool-b.dmg", size: 0)]
		XCTAssertNil(GitHubAssetPicker.pick(unknownSize, machine: .arm64))
	}

	func testAmbiguityPicksNothing() {
		XCTAssertNil(pick(["Tool-a.dmg", "Tool-b.dmg"]))
		XCTAssertNil(pick(["Tool-mac-1.zip", "Tool-mac-2.zip"]))
		XCTAssertNil(pick(["Tool-mac-arm64.zip", "Tool-macos-aarch64.zip"]))
		// A clearly better one still wins.
		XCTAssertEqual(pick(["Tool-a.dmg", "Tool-b.dmg", "Tool-mac-arm64.dmg"]), "Tool-mac-arm64.dmg")
		XCTAssertNil(pick([]))
	}

	func testTooBigAndForeignAddressesAreDropped() {
		XCTAssertNil(GitHubAssetPicker.pick([asset("Tool.dmg", size: GitHubAssetPicker.maximumSize + 1)], machine: .arm64))
		XCTAssertNotNil(GitHubAssetPicker.pick([asset("Tool.dmg", size: GitHubAssetPicker.maximumSize)], machine: .arm64))
		for url in ["http://github.com/example/tool/Tool.dmg", "https://example.test/Tool.dmg", "https://github.com.example.test/Tool.dmg",
					"https://objects.githubusercontent.com/Tool.dmg", "file:///tmp/Tool.dmg", "ftp://github.com/Tool.dmg"] {
			XCTAssertNil(GitHubAssetPicker.pick([asset("Tool.dmg", url: url)], machine: .arm64), url)
		}
		XCTAssertNotNil(GitHubAssetPicker.pick([asset("Tool.dmg", url: "https://GitHub.com/example/tool/Tool.dmg")], machine: .arm64))
	}

	func testNamesAreReadCaseInsensitively() {
		XCTAssertEqual(pick(["TOOL-MACOS-ARM64.ZIP"]), "TOOL-MACOS-ARM64.ZIP")
		XCTAssertNil(pick(["TOOL-WINDOWS.DMG"]))
	}
}


// MARK: - Release assets and update building

final class GitHubReleaseAssetsTests: XCTestCase {

	private let repo = GitHubRepository(owner: "example", name: "tool")

	private func bundle(version: String = "1.0.0") -> App.Bundle {
		App.Bundle(version: Version(versionNumber: version, buildNumber: nil), name: "Tool", bundleIdentifier: "test.example.tool", fileURL: URL(fileURLWithPath: "/Users/demo/Applications/Tool.app"), source: .none, architecture: .unknown)
	}

	private func asset(_ name: String, size: Int64 = 10) -> GitHubAsset {
		GitHubAsset(name: name, downloadURL: URL(string: "https://github.com/example/tool/releases/download/v2.0.0/\(name)")!, size: size)
	}

	private func release(assets: [GitHubAsset]) -> GitHubRelease {
		GitHubRelease(tag: "v2.0.0", htmlURL: "https://github.com/example/tool/releases/tag/v2.0.0", bodyHTML: nil, publishedAt: nil, assets: assets)
	}

	func testAssetsAreParsedAndMalformedEntriesSkipped() throws {
		let object: [String: Any] = [
			"tag_name": "v2.0.0",
			"assets": [
				["name": "Tool-mac.zip", "browser_download_url": "https://github.com/example/tool/releases/download/v2.0.0/Tool-mac.zip", "size": 1234],
				["name": "no-url.zip"],
				["browser_download_url": "https://github.com/example/tool/releases/download/v2.0.0/no-name.zip", "size": 1],
				["name": 5, "browser_download_url": "x"],
				"not an object",
				["name": "Tool.dmg", "browser_download_url": "https://github.com/example/tool/releases/download/v2.0.0/Tool.dmg"],
			],
		]
		let release = try XCTUnwrap(GitHubRelease.parse(JSONSerialization.data(withJSONObject: object)))
		XCTAssertEqual(release.assets.map(\.name), ["Tool-mac.zip", "Tool.dmg"])
		XCTAssertEqual(release.assets.first?.size, 1234)
		XCTAssertEqual(release.assets.first?.downloadURL.absoluteString, "https://github.com/example/tool/releases/download/v2.0.0/Tool-mac.zip")
		XCTAssertEqual(release.assets.last?.size, 0)
	}

	func testReleaseWithoutAssetsHasNone() throws {
		XCTAssertEqual(try XCTUnwrap(GitHubRelease.parse(Data(#"{"tag_name":"v1"}"#.utf8))).assets, [])
		XCTAssertEqual(try XCTUnwrap(GitHubRelease.parse(Data(#"{"tag_name":"v1","assets":"nope"}"#.utf8)).map { $0.assets }), [])
	}

	func testOldCacheEntryWithoutAssetsStillDecodes() throws {
		let json = #"{"etag":"abc","fetchedAt":0,"tag":"v2.0.0","htmlURL":"https://github.com/example/tool/releases/tag/v2.0.0","bodyHTML":null}"#
		let entry = try JSONDecoder().decode(GitHubReleaseCacheEntry.self, from: Data(json.utf8))
		XCTAssertNil(entry.assets)
		XCTAssertEqual(entry.release.assets, [])
		XCTAssertEqual(entry.release.tag, "v2.0.0")
	}

	func testCacheEntryKeepsAssets() throws {
		let entry = GitHubReleaseCacheEntry(etag: nil, fetchedAt: Date(timeIntervalSince1970: 0), tag: "v2", htmlURL: "", bodyHTML: nil, publishedAt: nil, assets: [asset("Tool.dmg")])
		let decoded = try JSONDecoder().decode(GitHubReleaseCacheEntry.self, from: JSONEncoder().encode(entry))
		XCTAssertEqual(decoded.release.assets.map(\.name), ["Tool.dmg"])
	}

	func testUpdateInstallsItselfWhenOneAssetFits() throws {
		let update = try GitHubReleaseCheckerOperation.makeUpdate(for: bundle(), release: release(assets: [asset("Tool-mac-arm64.zip"), asset("Tool-mac-x64.zip"), asset("Tool.pkg")]), repository: repo, machine: .arm64).get()
		XCTAssertTrue(update.usesBuiltInUpdater)
		XCTAssertNil(update.externalUpdaterName)
		XCTAssertEqual(update.source, .github)
		if case .builtIn = update.updateAction {} else { XCTFail("Expected a built in action") }
	}

	func testUpdateOpensThePageWithoutAFittingAsset() throws {
		for assets in [[], [asset("Tool.pkg")], [asset("Tool-a.dmg", size: 10), asset("Tool-b.dmg", size: 11)], [asset("Tool-mac-x64.zip")]] {
			let update = try GitHubReleaseCheckerOperation.makeUpdate(for: bundle(), release: release(assets: assets), repository: repo, machine: .arm64).get()
			XCTAssertEqual(update.externalUpdaterName, "GitHub", "\(assets.map(\.name))")
			XCTAssertFalse(update.usesBuiltInUpdater)
		}
	}

	func testAnAutomaticInstallNeedsTheBuiltInAction() throws {
		let builtIn = try GitHubReleaseCheckerOperation.makeUpdate(for: bundle(), release: release(assets: [asset("Tool.dmg")]), repository: repo, machine: .arm64).get()
		let external = try GitHubReleaseCheckerOperation.makeUpdate(for: bundle(), release: release(assets: []), repository: repo, machine: .arm64).get()
		let make = { (update: App.Update) in App(bundle: update.app, update: .success(update), isIgnored: false) }
		XCTAssertTrue(AutoInstaller.isEligibleSource(make(builtIn)))
		XCTAssertFalse(AutoInstaller.isEligibleSource(make(external)))
	}

	func testRedirectsAreOnlyFollowedToGitHub() {
		let allowed = { (url: String) in GitHubUpdateOperation.isAllowedRedirect(URL(string: url)!) }
		XCTAssertTrue(allowed("https://github.com/example/tool/releases/download/v2/Tool.zip"))
		XCTAssertTrue(allowed("https://objects.githubusercontent.com/github-production-release-asset/1"))
		XCTAssertTrue(allowed("https://release-assets.githubusercontent.com/x"))
		XCTAssertTrue(allowed("https://GitHub.com/a"))
		XCTAssertFalse(allowed("http://github.com/a"))
		XCTAssertFalse(allowed("http://objects.githubusercontent.com/a"))
		XCTAssertFalse(allowed("https://githubusercontent.com/a"))
		XCTAssertFalse(allowed("https://evilgithubusercontent.com/a"))
		XCTAssertFalse(allowed("https://github.com.example.test/a"))
		XCTAssertFalse(allowed("https://example.test/githubusercontent.com"))
		XCTAssertFalse(allowed("https://www.github.com/a"))
		XCTAssertFalse(allowed("file:///tmp/a"))
		XCTAssertFalse(allowed("ftp://github.com/a"))
	}

	func testGitHubIsALogMethod() throws {
		XCTAssertEqual(UpdateLogEntry.Method.github.title, "GitHub")
		XCTAssertEqual(UpdateLogEntry.Method(rawValue: "github"), .github)
		// Old log files only know the other methods and still decode.
		XCTAssertEqual(UpdateLogEntry.Method(rawValue: "sparkle"), .sparkle)
	}
}


// MARK: - Extracting

final class GitHubExtractTests: XCTestCase {

	private let fileManager = FileManager.default
	private var directory: URL!

	override func setUpWithError() throws {
		self.directory = fileManager.temporaryDirectory.appendingPathComponent("GitHubExtractTests-\(UUID().uuidString)", isDirectory: true)
		try fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
	}

	override func tearDown() {
		try? fileManager.removeItem(at: self.directory)
		super.tearDown()
	}

	private func makeApp(in parent: URL, bundle: String = "com.example.extract") throws -> URL {
		let app = parent.appendingPathComponent("Extract.app", isDirectory: true)
		let contents = app.appendingPathComponent("Contents", isDirectory: true)
		try fileManager.createDirectory(at: contents, withIntermediateDirectories: true)
		let plist: [String: Any] = ["CFBundleIdentifier": bundle, "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1", "CFBundleName": "Extract"]
		try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
		return app
	}

	private func tool(_ path: String, _ arguments: [String]) throws {
		let result = ProcessRunner.run(URL(fileURLWithPath: path), arguments: arguments, timeout: 120)
		XCTAssertTrue(result.succeeded, result.errorString)
	}

	private func folder(_ name: String) -> URL {
		self.directory.appendingPathComponent(name, isDirectory: true)
	}

	func testZipIsExtractedIntoTheFolder() throws {
		let source = folder("zip-src")
		let app = try makeApp(in: source)
		let archive = self.directory.appendingPathComponent("a.zip")
		try tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, archive.path])

		let target = folder("out")
		let found = try UpdateArchiveInspector.extractApp(archive: archive, bundleIdentifier: "com.example.extract", into: target).get()
		XCTAssertEqual(found.lastPathComponent, "Extract.app")
		XCTAssertTrue(found.resolvingSymlinksInPath().path.hasPrefix(target.resolvingSymlinksInPath().path + "/"))
		XCTAssertTrue(fileManager.fileExists(atPath: found.appendingPathComponent("Contents/Info.plist").path))
	}

	func testTarIsExtractedIntoTheFolder() throws {
		let source = folder("tar-src")
		try makeApp(in: source)
		let archive = self.directory.appendingPathComponent("a.tar.gz")
		try tool("/usr/bin/tar", ["-czf", archive.path, "-C", source.path, "Extract.app"])

		let target = folder("out")
		let found = try UpdateArchiveInspector.extractApp(archive: archive, bundleIdentifier: "com.example.extract", into: target).get()
		XCTAssertEqual(found.lastPathComponent, "Extract.app")
		XCTAssertTrue(found.resolvingSymlinksInPath().path.hasPrefix(target.resolvingSymlinksInPath().path + "/"))
	}

	func testAnotherAppOrAnUnknownFileFails() throws {
		let source = folder("zip-src")
		let app = try makeApp(in: source)
		let archive = self.directory.appendingPathComponent("a.zip")
		try tool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, archive.path])
		XCTAssertEqual(UpdateArchiveInspector.extractApp(archive: archive, bundleIdentifier: "com.example.other", into: folder("out1")), .failure(.appNotFound))

		let text = self.directory.appendingPathComponent("a.txt")
		try Data("hello".utf8).write(to: text)
		XCTAssertEqual(UpdateArchiveInspector.extractApp(archive: text, bundleIdentifier: "com.example.extract", into: folder("out2")), .failure(.unsupportedFormat))
		let pkg = self.directory.appendingPathComponent("a.pkg")
		try Data("hello".utf8).write(to: pkg)
		XCTAssertEqual(UpdateArchiveInspector.extractApp(archive: pkg, bundleIdentifier: "com.example.extract", into: folder("out3")), .failure(.unsupportedFormat))
	}

	func testDiskImageAppIsCopiedOutAndTheImageDetached() throws {
		let source = folder("dmg-src")
		try makeApp(in: source)
		let image = self.directory.appendingPathComponent("extract-test.dmg")
		let create = ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/hdiutil"), arguments: ["create", "-srcfolder", source.path, "-format", "UDZO", "-volname", "T", image.path], timeout: 120)
		guard create.succeeded else { throw XCTSkip("hdiutil cannot create disk images here") }

		let target = folder("out")
		let result = UpdateArchiveInspector.extractApp(archive: image, bundleIdentifier: "com.example.extract", into: target)
		if case .failure(.extractionFailed) = result { throw XCTSkip("hdiutil cannot mount disk images here") }
		let found = try result.get()
		XCTAssertEqual(found.lastPathComponent, "Extract.app")
		XCTAssertTrue(found.resolvingSymlinksInPath().path.hasPrefix(target.resolvingSymlinksInPath().path + "/"))
		XCTAssertTrue(fileManager.fileExists(atPath: found.appendingPathComponent("Contents/Info.plist").path))

		// The image is detached, and its mount folder is gone.
		let info = ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/hdiutil"), arguments: ["info", "-plist"], timeout: 60)
		XCTAssertFalse(info.outputString.contains("extract-test.dmg"), "The test image is still attached")
		let names = (try? fileManager.contentsOfDirectory(atPath: target.path)) ?? []
		XCTAssertEqual(names, ["Extract.app"])
	}
}


// MARK: - The operation

final class GitHubUpdateOperationTests: XCTestCase {

	private let fileManager = FileManager.default
	private var directory: URL!

	override func setUpWithError() throws {
		self.directory = fileManager.temporaryDirectory.appendingPathComponent("GitHubUpdateTests-\(UUID().uuidString)", isDirectory: true)
		try fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
	}

	override func tearDown() {
		try? fileManager.removeItem(at: self.directory)
		super.tearDown()
	}

	// MARK: Helpers

	private static let bundleIdentifier = "com.example.githubinstall"

	@discardableResult
	private func makeApp(in parent: URL, version: String, bundle: String = GitHubUpdateOperationTests.bundleIdentifier) throws -> URL {
		let app = parent.appendingPathComponent("Target.app", isDirectory: true)
		let contents = app.appendingPathComponent("Contents", isDirectory: true)
		try fileManager.createDirectory(at: contents, withIntermediateDirectories: true)
		let plist: [String: Any] = ["CFBundleIdentifier": bundle, "CFBundleShortVersionString": version, "CFBundleVersion": version, "CFBundleName": "Target"]
		try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
		return app
	}

	private func signature(_ team: String?, status: CodeSignatureInfo.Status = .valid) -> CodeSignatureInfo {
		CodeSignatureInfo(status: status, kind: .developerID, teamIdentifier: team, isTeamVerified: true, developerName: nil)
	}

	private func version(of app: URL) -> String? {
		UpdateLog.readInstalledInfo(at: app)?.version.versionNumber
	}

	/// Everything one run of the operation needs, all inside the temporary folder.
	private final class Fixture {
		let operation: GitHubUpdateOperation
		let app: URL
		let log: UpdateLog
		let store: AppBackupStore
		let work: URL
		let trashFolder: URL
		let notices: Notices

		final class Notices: @unchecked Sendable {
			private let lock = NSLock()
			private var values = [UpdateBlockedNotice]()
			func add(_ notice: UpdateBlockedNotice) { lock.lock(); values.append(notice); lock.unlock() }
			var all: [UpdateBlockedNotice] { lock.lock(); defer { lock.unlock() }; return values }
		}

		init(operation: GitHubUpdateOperation, app: URL, log: UpdateLog, store: AppBackupStore, work: URL, trashFolder: URL, notices: Notices) {
			self.notices = notices
			self.operation = operation
			self.app = app
			self.log = log
			self.store = store
			self.work = work
			self.trashFolder = trashFolder
		}

		var trashed: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: trashFolder.path)) ?? []).sorted() }
		/// Folders the operation left in its working directory.
		var leftovers: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []) }
	}

	/// Builds an installed app (version 1.0) and an archive with a candidate app.
	///
	/// - parameter candidateVersion: The version inside the archive.
	/// - parameter candidateBundle: The bundle identifier inside the archive.
	private func fixture(
		candidateVersion: String = "2.0", candidateBundle: String = GitHubUpdateOperationTests.bundleIdentifier,
		automatic: Bool = false, installedTeam: String? = "AAAAAAAAAA", candidate: CodeSignatureInfo? = nil,
		running: Bool = false, gatekeeper: Bool = true, failingBackup: Bool = false, trashFails: Bool = false, archiveExists: Bool = true,
		onSignatureRead: (@Sendable (GitHubUpdateOperation?) -> Void)? = nil
	) throws -> Fixture {
		let installedFolder = self.directory.appendingPathComponent("Applications", isDirectory: true)
		let app = try makeApp(in: installedFolder, version: "1.0")

		let source = self.directory.appendingPathComponent("candidate-src", isDirectory: true)
		let candidateApp = try makeApp(in: source, version: candidateVersion, bundle: candidateBundle)
		let served = self.directory.appendingPathComponent("served", isDirectory: true)
		try fileManager.createDirectory(at: served, withIntermediateDirectories: true)
		let archive = served.appendingPathComponent("Target-2.0-mac.zip")
		if archiveExists {
			let result = ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-c", "-k", "--keepParent", candidateApp.path, archive.path], timeout: 120)
			XCTAssertTrue(result.succeeded, result.errorString)
		}
		let asset = GitHubAsset(name: archive.lastPathComponent, downloadURL: archive, size: 100)

		let work = self.directory.appendingPathComponent("work", isDirectory: true)
		let trashFolder = self.directory.appendingPathComponent("trash", isDirectory: true)
		try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
		try fileManager.createDirectory(at: trashFolder, withIntermediateDirectories: true)

		let log = UpdateLog(fileURL: self.directory.appendingPathComponent("log/UpdateLog.json"))
		let store = AppBackupStore(rootURL: self.directory.appendingPathComponent("backups", isDirectory: true), maximumTotalSize: failingBackup ? 1 : AppBackupStore.maximumTotalSize, requiredFreeSpaceMargin: 0)
		let installedPath = app.resolvingSymlinksInPath().path
		let installedSignature = signature(installedTeam)
		let candidateSignature = candidate ?? signature("AAAAAAAAAA")

		final class Box: @unchecked Sendable { weak var operation: GitHubUpdateOperation? }
		let box = Box()
		let notices = Fixture.Notices()

		let operation = GitHubUpdateOperation(
			bundleIdentifier: Self.bundleIdentifier, appIdentifier: app, asset: asset,
			options: .init(isAutomatic: automatic), timeout: 60, workingDirectory: work,
			updateLog: log, infoReader: UpdateLog.readInstalledInfo(at:), backupStore: store,
			signatureReader: { url in
				onSignatureRead?(box.operation)
				return url.resolvingSymlinksInPath().path == installedPath ? installedSignature : candidateSignature
			},
			isAcceptedByGatekeeper: { _ in gatekeeper },
			isRunning: { _ in running },
			trash: { [fileManager] url in
				if trashFails { throw CocoaError(.fileWriteNoPermission) }
				let destination = trashFolder.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)", isDirectory: true)
				try fileManager.moveItem(at: url, to: destination)
				return destination
			},
			notify: { notices.add($0) }
		)
		box.operation = operation
		operation.recordRetryDelays = []
		return Fixture(operation: operation, app: app, log: log, store: store, work: work, trashFolder: trashFolder, notices: notices)
	}

	/// Starts over with an empty folder, between the rounds of a test.
	private func resetDirectory() throws {
		try fileManager.removeItem(at: self.directory)
		try fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
	}

	private func run(_ fixture: Fixture) {
		fixture.operation.start()
		XCTAssertTrue(fixture.operation.isFinished)
	}

	private func assertUntouched(_ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line) {
		XCTAssertEqual(self.version(of: fixture.app), "1.0", "The installed app must not change", file: file, line: line)
		XCTAssertEqual(fixture.trashed, [], "Nothing may be trashed", file: file, line: line)
		XCTAssertNil(fixture.operation.pendingBackup, file: file, line: line)
		XCTAssertEqual(fixture.leftovers, [], "The working folder must be removed", file: file, line: line)
	}

	// MARK: Tests

	func testInstallsTheNewVersionAndKeepsTheOldOneInTheTrashAndTheBackup() throws {
		let fixture = try self.fixture()
		run(fixture)

		XCTAssertNil(fixture.operation.error)
		XCTAssertEqual(self.version(of: fixture.app), "2.0")
		XCTAssertEqual(fixture.operation.signatureVerdict, .passed(teamIdentifier: "AAAAAAAAAA"))

		// The old app is in the (temporary) trash.
		let trashed = try XCTUnwrap(fixture.trashed.first)
		XCTAssertEqual(fixture.trashed.count, 1)
		XCTAssertEqual(self.version(of: fixture.trashFolder.appendingPathComponent(trashed)), "1.0")

		// The log entry names GitHub and its backup is committed.
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(fixture.log.entries.count, 1)
		XCTAssertEqual(entry.method, .github)
		XCTAssertNil(entry.outcome)
		XCTAssertEqual(entry.fromVersion, "1.0")
		XCTAssertEqual(entry.toVersion, "2.0")
		XCTAssertNil(entry.isAutomatic)
		let backupID = try XCTUnwrap(entry.backupID)
		let backup = try XCTUnwrap(fixture.store.backup(id: backupID))
		XCTAssertEqual(backup.bundleIdentifier, Self.bundleIdentifier)

		XCTAssertEqual(fixture.leftovers, [])
		XCTAssertTrue(fixture.notices.all.isEmpty)
	}

	func testAutomaticInstallIsMarkedAutomatic() throws {
		let fixture = try self.fixture(automatic: true)
		run(fixture)
		XCTAssertNil(fixture.operation.error)
		XCTAssertEqual(self.version(of: fixture.app), "2.0")
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(entry.method, .github)
		XCTAssertEqual(entry.isAutomatic, true)
		XCTAssertNotNil(entry.backupID)
	}

	func testAnotherDeveloperIsBlockedAndNothingChanges() throws {
		let fixture = try self.fixture(candidate: signature("BBBBBBBBBB"))
		run(fixture)

		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(fixture.log.entries.count, 1)
		XCTAssertEqual(entry.outcome, .blocked)
		XCTAssertEqual(entry.method, .github)
		XCTAssertEqual(fixture.notices.all.count, 1)
		if case .teamChanged = fixture.operation.signatureVerdict {} else { XCTFail("\(String(describing: fixture.operation.signatureVerdict))") }
	}

	func testUnsignedAndBrokenUpdatesAreBlocked() throws {
		for candidate in [signature(nil, status: .unsigned), signature("AAAAAAAAAA", status: .invalid), signature(nil, status: .adHoc)] {
			let fixture = try self.fixture(candidate: candidate)
			run(fixture)
			XCTAssertNotNil(fixture.operation.error, "\(candidate)")
			self.assertUntouched(fixture)
			XCTAssertEqual(fixture.log.entries.first?.outcome, .blocked)
			try resetDirectory()
		}
	}

	func testBlockedAutomaticUpdateIsLoggedWithoutAnAlert() throws {
		let fixture = try self.fixture(automatic: true, candidate: signature("BBBBBBBBBB"))
		run(fixture)
		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(fixture.log.entries.count, 1)
		XCTAssertEqual(entry.outcome, .blocked)
		XCTAssertEqual(entry.isAutomatic, true)
		XCTAssertTrue(fixture.notices.all.isEmpty)
	}

	func testAutomaticUpdateIsSkippedWhenAppleDidNotCheckIt() throws {
		let fixture = try self.fixture(automatic: true, gatekeeper: false)
		run(fixture)
		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		XCTAssertEqual(fixture.log.entries.map(\.outcome), [.skippedUnverified])
	}

	func testManualUpdateDoesNotNeedNotarization() throws {
		let fixture = try self.fixture(gatekeeper: false)
		run(fixture)
		XCTAssertNil(fixture.operation.error)
		XCTAssertEqual(self.version(of: fixture.app), "2.0")
	}

	func testAutomaticUpdateIsSkippedWhenTheInstalledAppHasNoDeveloper() throws {
		let fixture = try self.fixture(automatic: true, installedTeam: nil)
		run(fixture)

		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		XCTAssertEqual(fixture.operation.signatureVerdict, .notComparable)
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(fixture.log.entries.count, 1)
		XCTAssertEqual(entry.outcome, .skippedUnverified)
		XCTAssertEqual(entry.isAutomatic, true)
	}

	func testManualUpdateOfAnAppWithoutDeveloperGoesOnWhenTheNewVersionIsSigned() throws {
		for candidate in [signature("BBBBBBBBBB"), signature(nil, status: .adHoc)] {
			let fixture = try self.fixture(installedTeam: nil, candidate: candidate)
			run(fixture)
			XCTAssertNil(fixture.operation.error, "\(candidate)")
			XCTAssertEqual(self.version(of: fixture.app), "2.0")
			XCTAssertEqual(fixture.log.entries.first?.method, .github)
			try resetDirectory()
		}
	}

	func testManualUpdateOfAnAppWithoutDeveloperIsBlockedWhenTheNewVersionIsUnsigned() throws {
		for candidate in [signature(nil, status: .unsigned), signature("BBBBBBBBBB", status: .invalid)] {
			let fixture = try self.fixture(installedTeam: nil, candidate: candidate)
			run(fixture)
			XCTAssertNotNil(fixture.operation.error, "\(candidate)")
			self.assertUntouched(fixture)
			XCTAssertEqual(fixture.log.entries.first?.outcome, .blocked)
			XCTAssertEqual(fixture.notices.all.count, 1)
			try resetDirectory()
		}
	}

	func testAVersionThatIsNotNewerFails() throws {
		for version in ["1.0", "0.9"] {
			let fixture = try self.fixture(candidateVersion: version)
			run(fixture)
			XCTAssertNotNil(fixture.operation.error, version)
			self.assertUntouched(fixture)
			XCTAssertTrue(fixture.log.entries.isEmpty)
			try resetDirectory()
		}
	}

	func testARunningAppIsNotReplaced() throws {
		let fixture = try self.fixture(running: true)
		run(fixture)
		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		XCTAssertTrue(fixture.log.entries.isEmpty)

	}

	func testAnArchiveWithoutTheAppFails() throws {
		let fixture = try self.fixture(candidateBundle: "com.example.somethingelse")
		run(fixture)
		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		XCTAssertTrue(fixture.log.entries.isEmpty)
	}

	func testAMissingDownloadFails() throws {
		let fixture = try self.fixture(archiveExists: false)
		run(fixture)
		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		XCTAssertTrue(fixture.log.entries.isEmpty)
	}

	func testCancellingLeavesTheAppUntouched() throws {
		let fixture = try self.fixture(onSignatureRead: { $0?.cancel() })
		run(fixture)

		XCTAssertNil(fixture.operation.error)
		XCTAssertTrue(fixture.operation.isCancelled)
		self.assertUntouched(fixture)
		XCTAssertTrue(fixture.log.entries.isEmpty)
	}

	func testAutomaticUpdateWithoutABackupIsSkipped() throws {
		let fixture = try self.fixture(automatic: true, failingBackup: true)
		run(fixture)
		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		let entry = try XCTUnwrap(fixture.log.entries.first)
		XCTAssertEqual(fixture.log.entries.count, 1)
		XCTAssertEqual(entry.outcome, .skippedNoBackup)
	}

	func testManualUpdateGoesOnWithoutABackup() throws {
		let fixture = try self.fixture(failingBackup: true)
		run(fixture)
		XCTAssertNil(fixture.operation.error)
		XCTAssertEqual(self.version(of: fixture.app), "2.0")
		XCTAssertNil(fixture.log.entries.first?.backupID)
	}

	func testATrashThatFailsLeavesTheAppInPlace() throws {
		let fixture = try self.fixture(trashFails: true)
		run(fixture)
		XCTAssertNotNil(fixture.operation.error)
		XCTAssertEqual(self.version(of: fixture.app), "1.0")
		XCTAssertEqual(fixture.trashed, [])
		XCTAssertEqual(fixture.leftovers, [])
		XCTAssertTrue(fixture.log.entries.isEmpty)
		XCTAssertNil(fixture.operation.pendingBackup)
	}

	func testAFolderThatCannotBeWrittenFailsWithoutChanges() throws {
		let fixture = try self.fixture()
		let folder = fixture.app.deletingLastPathComponent()
		try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
		defer { try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
		try XCTSkipIf(fileManager.isWritableFile(atPath: folder.path), "The folder is writable even without permission (running as root)")

		run(fixture)
		XCTAssertNotNil(fixture.operation.error)
		self.assertUntouched(fixture)
		XCTAssertTrue(fixture.log.entries.isEmpty)
	}
}
