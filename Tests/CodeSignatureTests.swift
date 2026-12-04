//
//  CodeSignatureTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class CodeSignatureTests: XCTestCase {

	// MARK: Name parsing

	func testDeveloperIDNameLosesPrefixAndTeam() {
		XCTAssertEqual(CodeSignatureInfo.developerName(fromSubject: "Developer ID Application: Example Corporation (ABCDE12345)"), "Example Corporation")
	}

	func testDevelopmentNameLosesPrefixAndTeam() {
		XCTAssertEqual(CodeSignatureInfo.developerName(fromSubject: "Apple Development: Jane Doe (ABCDE12345)"), "Jane Doe")
	}

	func testAnonymousAppStoreSubjectHasNoName() {
		XCTAssertNil(CodeSignatureInfo.developerName(fromSubject: "Apple Mac OS Application Signing"))
	}

	func testPlainNameStaysAsIs() {
		XCTAssertEqual(CodeSignatureInfo.developerName(fromSubject: "Example Software"), "Example Software")
		XCTAssertEqual(CodeSignatureInfo.developerName(fromSubject: "Example (Europe) Ltd"), "Example (Europe) Ltd")
	}

	func testEmptyNameIsNil() {
		XCTAssertNil(CodeSignatureInfo.developerName(fromSubject: "  "))
	}

	// MARK: Reading

	private var directory: URL!

	override func setUpWithError() throws {
		self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("CodeSignatureTests-\(UUID().uuidString)", isDirectory: true)
		try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
		let directory = self.directory!
		addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
	}

	/// A minimal bundle whose executable is a shell script.
	private func makeBundle(named name: String = "Sample") throws -> URL {
		let bundle = self.directory.appendingPathComponent("\(name).app", isDirectory: true)
		let macOS = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
		try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
		let plist: [String: Any] = ["CFBundleExecutable": "run", "CFBundleIdentifier": "test.example.\(name.lowercased())", "CFBundleName": name, "CFBundlePackageType": "APPL", "CFBundleVersion": "1"]
		try (plist as NSDictionary).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
		let script = macOS.appendingPathComponent("run")
		try Data("#!/bin/sh\nexit 0\n".utf8).write(to: script)
		try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
		return bundle
	}

	func testSystemAppIsValidAppleSoftware() {
		let info = CodeSignatureInfo.read(at: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
		XCTAssertEqual(info.status, .valid)
		XCTAssertEqual(info.kind, .apple)
		XCTAssertEqual(info.notarization, .notApplicable)
	}

	func testUnsignedBundleIsUnsigned() throws {
		let info = CodeSignatureInfo.read(at: try self.makeBundle())
		XCTAssertEqual(info.status, .unsigned)
		XCTAssertEqual(info.kind, .none)
		XCTAssertEqual(info.notarization, .notApplicable)
	}

	func testAdHocSignedBundleIsAdHoc() throws {
		let codesign = URL(fileURLWithPath: "/usr/bin/codesign")
		try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: codesign.path), "codesign is not available")
		let bundle = try self.makeBundle(named: "AdHoc")
		let process = Process()
		process.executableURL = codesign
		process.arguments = ["--force", "--sign", "-", bundle.path]
		process.standardOutput = FileHandle.nullDevice
		process.standardError = FileHandle.nullDevice
		try process.run()
		process.waitUntilExit()
		try XCTSkipUnless(process.terminationStatus == 0, "codesign could not sign the sample bundle")
		let info = CodeSignatureInfo.read(at: bundle)
		XCTAssertEqual(info.status, .adHoc)
		XCTAssertEqual(info.notarization, .notApplicable)
	}

	// MARK: Store

	private func wait(for condition: @escaping () -> Bool) async throws {
		for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
	}

	@MainActor
	func testCacheHitDoesNotReadAgain() async throws {
		let reads = Counter()
		let store = CodeSignatureStore(reader: { _ in reads.increment(); return .unsigned })
		let url = URL(fileURLWithPath: "/Applications/A.app")
		var results = [CodeSignatureInfo]()
		store.signature(for: url, cacheKey: "a") { results.append($0) }
		try await self.wait { results.count == 1 }
		store.signature(for: url, cacheKey: "a") { results.append($0) }
		XCTAssertEqual(results.count, 2, "A cached result is delivered right away")
		XCTAssertEqual(reads.value, 1)
	}

	@MainActor
	func testDuplicateRequestsShareOneRead() async throws {
		let reads = Counter()
		let store = CodeSignatureStore(reader: { _ in reads.increment(); return .unsigned })
		let url = URL(fileURLWithPath: "/Applications/A.app")
		var delivered = 0
		store.signature(for: url, cacheKey: "a") { _ in delivered += 1 }
		store.signature(for: url, cacheKey: "a") { _ in delivered += 1 }
		try await self.wait { delivered == 2 }
		XCTAssertEqual(delivered, 2)
		XCTAssertEqual(reads.value, 1)
	}

	@MainActor
	func testCancelledRequestIsNotReadOrDelivered() async throws {
		let reads = Counter()
		let gate = DispatchSemaphore(value: 0)
		let store = CodeSignatureStore(reader: { url in
			if url.lastPathComponent == "Blocker.app" { gate.wait() }
			reads.increment()
			return .unsigned
		})
		var delivered = [String]()
		store.signature(for: URL(fileURLWithPath: "/Applications/Blocker.app"), cacheKey: "blocker") { _ in delivered.append("blocker") }
		let stale = store.signature(for: URL(fileURLWithPath: "/Applications/Stale.app"), cacheKey: "stale") { _ in delivered.append("stale") }
		store.signature(for: URL(fileURLWithPath: "/Applications/Fresh.app"), cacheKey: "fresh") { _ in delivered.append("fresh") }
		stale?.cancel()
		gate.signal()
		try await self.wait { delivered.contains("fresh") }
		XCTAssertEqual(delivered.sorted(), ["blocker", "fresh"])
		XCTAssertEqual(reads.value, 2)
		XCTAssertNil(store.cached(cacheKey: "stale"))
	}

	@MainActor
	func testResetForgetsResults() async throws {
		let store = CodeSignatureStore(reader: { _ in .unsigned })
		var count = 0
		store.signature(for: URL(fileURLWithPath: "/Applications/A.app"), cacheKey: "a") { _ in count += 1 }
		try await self.wait { count == 1 }
		XCTAssertNotNil(store.cached(cacheKey: "a"))
		store.reset()
		XCTAssertNil(store.cached(cacheKey: "a"))
	}

	// MARK: Detail model

	@MainActor
	func testStaleSignatureIsNotAppliedInDetailModel() async throws {
		let gate = DispatchSemaphore(value: 0)
		let store = CodeSignatureStore(reader: { url in
			if url.lastPathComponent == "Alpha.app" {
				gate.wait()
				return CodeSignatureInfo(status: .valid, kind: .developerID, developerName: "Alpha Developer")
			}
			return CodeSignatureInfo(status: .adHoc)
		})
		let model = DetailModel(loader: { _, _ in }, signatureStore: store)
		model.show(self.app("Alpha"))
		XCTAssertTrue(model.isLoadingSignature)
		model.show(self.app("Beta"))
		// The store reads one app at a time, so Beta waits until Alpha's read ends.
		gate.signal()
		try await self.wait { model.signature != nil }
		XCTAssertEqual(model.signature?.status, .adHoc)
		try await Task.sleep(for: .milliseconds(100))
		XCTAssertEqual(model.signature?.status, .adHoc, "The result for the previous app must not replace the current one")
		XCTAssertFalse(model.isLoadingSignature)
		model.show(nil)
		XCTAssertNil(model.signature)
	}

	private func app(_ name: String) -> App {
		let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.signature.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/\(name).app"), source: .vendor)
		return App(bundle: bundle, update: nil, isIgnored: false)
	}
}

private final class Counter: @unchecked Sendable {
	private let lock = NSLock()
	private var count = 0
	var value: Int { self.lock.lock(); defer { self.lock.unlock() }; return self.count }
	func increment() { self.lock.lock(); self.count += 1; self.lock.unlock() }
}
