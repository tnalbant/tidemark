//
//  MachOArchitecture.swift
//  Latest
//

import Foundation

/// Which processor families an app's main executable runs on natively.
enum ArchitectureSupport: Equatable, Sendable {
	case appleSilicon
	case universal
	case intelOnly
	case unknown
}

/// Reads the architectures of a Mach-O executable from its header.
enum MachOArchitecture {
	private static let cpuTypeI386: UInt32 = 7
	private static let cpuTypeX86_64: UInt32 = 0x0100_0007
	private static let cpuTypeARM64: UInt32 = 0x0100_000C

	/// Determines the architecture support from the first bytes of a Mach-O file.
	///
	/// A fat header whose architecture list is cut off is judged by the entries that are present;
	/// without a single complete entry the result is `.unknown`.
	static func support(fromHeader data: Data) -> ArchitectureSupport {
		let bytes = [UInt8](data.prefix(4096))
		guard bytes.count >= 8, let magic = word(bytes, at: 0, bigEndian: true) else { return .unknown }

		var cpuTypes: [UInt32] = []
		switch magic {
		case 0xCAFE_BABE, 0xCAFE_BABF:
			let entrySize = magic == 0xCAFE_BABE ? 20 : 32
			guard let count = word(bytes, at: 4, bigEndian: true) else { return .unknown }
			let available = (bytes.count - 8) / entrySize
			for index in 0..<min(Int(count), available) {
				if let cpu = word(bytes, at: 8 + index * entrySize, bigEndian: true) { cpuTypes.append(cpu) }
			}
		case 0xFEED_FACF, 0xFEED_FACE:
			// Written big-endian by a big-endian producer: read the cputype the same way.
			if let cpu = word(bytes, at: 4, bigEndian: true) { cpuTypes.append(cpu) }
		case 0xCFFA_EDFE, 0xCEFA_EDFE:
			if let cpu = word(bytes, at: 4, bigEndian: false) { cpuTypes.append(cpu) }
		default:
			return .unknown
		}

		let hasARM = cpuTypes.contains(Self.cpuTypeARM64)
		let hasIntel = cpuTypes.contains(Self.cpuTypeX86_64) || cpuTypes.contains(Self.cpuTypeI386)
		switch (hasARM, hasIntel) {
		case (true, true): return .universal
		case (true, false): return .appleSilicon
		case (false, true): return .intelOnly
		default: return .unknown
		}
	}

	/// Determines the architecture support of the app at the given location. Returns `.unknown` on any failure.
	static func support(forAppAt url: URL) -> ArchitectureSupport {
		let plistURL = url.appendingPathComponent("Contents/Info.plist")
		guard let plistData = try? Data(contentsOf: plistURL),
			  let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
			  let executable = plist["CFBundleExecutable"] as? String, !executable.isEmpty,
			  !executable.contains("/") else { return .unknown }

		let executableURL = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
		guard let handle = try? FileHandle(forReadingFrom: executableURL) else { return .unknown }
		defer { try? handle.close() }
		guard let header = try? handle.read(upToCount: 4096) else { return .unknown }
		return support(fromHeader: header)
	}

	private static func word(_ bytes: [UInt8], at offset: Int, bigEndian: Bool) -> UInt32? {
		guard offset >= 0, offset + 4 <= bytes.count else { return nil }
		let slice = bytes[offset..<offset + 4].map { UInt32($0) }
		if bigEndian { return slice[0] << 24 | slice[1] << 16 | slice[2] << 8 | slice[3] }
		return slice[3] << 24 | slice[2] << 16 | slice[1] << 8 | slice[0]
	}
}
