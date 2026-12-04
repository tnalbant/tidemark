//
//  ArchitectureTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

final class ArchitectureTests: XCTestCase {
	private let x86: UInt32 = 0x0100_0007
	private let arm: UInt32 = 0x0100_000C
	private let i386: UInt32 = 7

	private func be(_ values: UInt32...) -> Data {
		Data(values.flatMap { [UInt8($0 >> 24), UInt8($0 >> 16 & 0xFF), UInt8($0 >> 8 & 0xFF), UInt8($0 & 0xFF)] })
	}

	private func le(_ values: UInt32...) -> Data {
		Data(values.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8 & 0xFF), UInt8($0 >> 16 & 0xFF), UInt8($0 >> 24)] })
	}

	private func fat(_ cpus: [UInt32], magic: UInt32 = 0xCAFE_BABE, count: UInt32? = nil) -> Data {
		var data = be(magic, count ?? UInt32(cpus.count))
		let entrySize = magic == 0xCAFE_BABE ? 20 : 32
		for cpu in cpus {
			var entry = be(cpu)
			entry.append(Data(count: entrySize - 4))
			data.append(entry)
		}
		return data
	}

	func testFatUniversal() {
		XCTAssertEqual(MachOArchitecture.support(fromHeader: fat([x86, arm])), .universal)
	}

	func testFat64Universal() {
		XCTAssertEqual(MachOArchitecture.support(fromHeader: fat([x86, arm], magic: 0xCAFE_BABF)), .universal)
	}

	func testFatIntelOnly() {
		XCTAssertEqual(MachOArchitecture.support(fromHeader: fat([x86])), .intelOnly)
	}

	func testThinHeaders() {
		XCTAssertEqual(MachOArchitecture.support(fromHeader: le(0xFEED_FACF, arm, 0, 0)), .appleSilicon)
		XCTAssertEqual(MachOArchitecture.support(fromHeader: le(0xFEED_FACF, x86, 0, 0)), .intelOnly)
		XCTAssertEqual(MachOArchitecture.support(fromHeader: le(0xFEED_FACE, i386, 0, 0)), .intelOnly)
	}

	func testByteSwappedThinHeader() {
		XCTAssertEqual(MachOArchitecture.support(fromHeader: be(0xFEED_FACF, arm, 0, 0)), .appleSilicon)
	}

	func testInvalidData() {
		XCTAssertEqual(MachOArchitecture.support(fromHeader: Data([1, 2, 3, 4, 5, 6, 7, 8, 9])), .unknown)
		XCTAssertEqual(MachOArchitecture.support(fromHeader: Data()), .unknown)
		XCTAssertEqual(MachOArchitecture.support(fromHeader: Data([0xCF, 0xFA])), .unknown)
	}

	/// A fat header announcing more entries than present is judged by the complete entries it contains.
	func testTruncatedFatDoesNotCrash() {
		XCTAssertEqual(MachOArchitecture.support(fromHeader: fat([x86], count: 5)), .intelOnly)
		XCTAssertEqual(MachOArchitecture.support(fromHeader: be(0xCAFE_BABE, 5)), .unknown)
		XCTAssertEqual(MachOArchitecture.support(fromHeader: be(0xCAFE_BABE, UInt32.max, x86)), .unknown)
	}

	// MARK: - On disk

	private func makeApp(executable: Data?) throws -> URL {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		let app = root.appendingPathComponent("Test.app", isDirectory: true)
		let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
		try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
		let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Test"], format: .xml, options: 0)
		try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
		if let executable { try executable.write(to: macOS.appendingPathComponent("Test")) }
		addTeardownBlock { try? FileManager.default.removeItem(at: root) }
		return app
	}

	func testDetectsArchitectureOfBundleOnDisk() throws {
		let app = try makeApp(executable: le(0xFEED_FACF, x86, 0, 0))
		XCTAssertEqual(MachOArchitecture.support(forAppAt: app), .intelOnly)
	}

	func testMissingExecutableIsUnknown() throws {
		let app = try makeApp(executable: nil)
		XCTAssertEqual(MachOArchitecture.support(forAppAt: app), .unknown)
		XCTAssertEqual(MachOArchitecture.support(forAppAt: URL(fileURLWithPath: "/nonexistent/Test.app")), .unknown)
	}

	// MARK: - Abandonment

	func testAbandonmentYears() {
		let now = Date()
		let calendar = Calendar.current
		func ago(years: Int = 0, months: Int = 0, days: Int = 0) -> Date {
			calendar.date(byAdding: DateComponents(year: -years, month: -months, day: -days), to: now)!
		}
		XCTAssertNil(App.abandonmentYears(latestRelease: nil, now: now))
		XCTAssertNil(App.abandonmentYears(latestRelease: ago(years: 1, months: 11), now: now))
		XCTAssertEqual(App.abandonmentYears(latestRelease: ago(years: 2, days: 1), now: now), 2)
		XCTAssertEqual(App.abandonmentYears(latestRelease: ago(years: 5), now: now), 5)
	}

	// MARK: - Row

	func testRowCarriesIntelOnly() {
		func row(_ architecture: ArchitectureSupport) -> AppRow {
			let bundle = App.Bundle(version: Version(versionNumber: "1", buildNumber: nil), name: "X", bundleIdentifier: "com.example.x", fileURL: URL(fileURLWithPath: "/Applications/X.app"), source: .none, architecture: architecture)
			return AppRow(app: App(bundle: bundle, update: nil, isIgnored: false))
		}
		XCTAssertTrue(row(.intelOnly).isIntelOnly)
		XCTAssertFalse(row(.universal).isIntelOnly)
		XCTAssertNotEqual(row(.intelOnly), row(.universal))
	}
}
