//
//  CodeSignature.swift
//  Latest
//

import Foundation
import Security
import os

/// What the code signature of an app says. Read locally with the Security framework, never over the network.
struct CodeSignatureInfo: Equatable {

	enum Status: Equatable {
		/// The signature is intact.
		case valid
		/// A signature exists, but it fails validation.
		case invalid
		/// Signed without a certificate chain.
		case adHoc
		/// No signature at all.
		case unsigned
	}

	/// Who vouches for the signing certificate.
	enum Kind: Equatable {
		case appStore
		/// Apple system software.
		case apple
		case developerID
		/// A certificate from Apple's developer program that is not meant for distribution, e.g. Apple Development.
		case development
		/// A certificate from another authority.
		case other
		case none
	}

	enum Notarization: Equatable {
		case notarized
		case notNotarized
		/// The check needs the network or could not be done.
		case unknown
		/// Apple software, App Store apps and apps without a certificate are not notarized separately.
		case notApplicable
	}

	var status: Status
	var kind: Kind = .none
	/// The team the signature names. Whoever signs can write any team here; `isTeamVerified` tells whether it is true.
	var teamIdentifier: String?
	/// Whether a certificate issued by Apple confirms `teamIdentifier`.
	var isTeamVerified = false
	var developerName: String?
	var notarization: Notarization = .notApplicable
	/// The `OSStatus` of a failed validation. Only for logging.
	var failureStatus: OSStatus?

	static let unsigned = CodeSignatureInfo(status: .unsigned)
}

// MARK: - Reading

extension CodeSignatureInfo {

	private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tidemark", category: "CodeSignature")

	private static let appleRequirement = "anchor apple"
	private static let appStoreRequirement = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9]"
	private static let developerIDRequirement = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13]"
	/// iPhone and iPad apps from the App Store and from TestFlight.
	private static let iOSStoreRequirement = "anchor apple generic and (certificate leaf[field.1.2.840.113635.100.6.1.3] or certificate leaf[field.1.2.840.113635.100.6.1.25.1])"
	private static let appleGenericRequirement = "anchor apple generic"
	private static let notarizedRequirement = "notarized"

	/// Subject names of certificates that do not name a developer.
	private static let anonymousSubjects: Set<String> = ["Apple Mac OS Application Signing", "Apple iPhone OS Application Signing", "TestFlight Beta Distribution", "Software Signing", "Apple Software Signing"]

	/// Reads the signature of the bundle at `url`. Validates the whole bundle, so it can take seconds for big apps.
	static func read(at url: URL) -> CodeSignatureInfo {
		self.read(at: url, flags: kSecCSStrictValidate)
	}

	/// Reads the signature of an update before it is installed. Also validates every architecture and all code inside the
	/// app, so nothing in the update can hide behind the signature of the app itself.
	static func readUpdate(at url: URL) -> CodeSignatureInfo {
		self.read(at: url, flags: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
	}

	private static func read(at url: URL, flags validationFlags: UInt32) -> CodeSignatureInfo {
		var staticCode: SecStaticCode?
		let createStatus = SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode)
		guard createStatus == errSecSuccess, let code = staticCode else {
			var info = CodeSignatureInfo(status: createStatus == errSecCSUnsigned ? .unsigned : .invalid)
			if info.status == .invalid { info.failureStatus = createStatus }
			return info
		}

		var validity = SecStaticCodeCheckValidityWithErrors(code, SecCSFlags(rawValue: validationFlags), nil, nil)
		if validity == errSecCSUnsigned { return .unsigned }

		// Apple signs iPhone and iPad apps with resource rules the Mac calls obsolete, so for them the resources are left out.
		// Never for updates: those apps are only updated by the App Store, and nothing in an update may stay unchecked.
		let isIOSStoreApp = self.isWrappedIOSApp(at: url) && satisfies(code, Self.iOSStoreRequirement)
		if validity == errSecCSWeakResourceRules, isIOSStoreApp, validationFlags & kSecCSCheckNestedCode == 0 {
			validity = SecStaticCodeCheckValidityWithErrors(code, SecCSFlags(rawValue: validationFlags | kSecCSDoNotValidateResources), nil, nil)
		}

		var information: CFDictionary?
		SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
		let dictionary = information as? [String: Any] ?? [:]

		let flags = (dictionary[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
		let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
		let isAdHoc = flags & SecCodeSignatureFlags.adhoc.rawValue != 0 || certificates.isEmpty

		var result = CodeSignatureInfo(status: .valid)
		result.teamIdentifier = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
		if validity != errSecSuccess {
			result.status = .invalid
			result.failureStatus = validity
			log.info("Signature of \(url.lastPathComponent, privacy: .public) failed validation: \(validity)")
		} else if isAdHoc {
			result.status = .adHoc
			return result
		}

		if let leaf = certificates.first, let subject = SecCertificateCopySubjectSummary(leaf) as String? {
			result.developerName = developerName(fromSubject: subject)
		}

		if satisfies(code, Self.appleRequirement) {
			result.kind = .apple
			result.developerName = "Apple"
		} else if isIOSStoreApp || satisfies(code, Self.appStoreRequirement) {
			result.kind = .appStore
		} else if satisfies(code, Self.developerIDRequirement) {
			result.kind = .developerID
		} else if satisfies(code, Self.appleGenericRequirement) {
			result.kind = .development
		} else {
			result.kind = .other
		}

		// Apple signs store apps itself, so the team they name is right. Every other certificate names its own team.
		if let team = result.teamIdentifier {
			result.isTeamVerified = result.kind == .appStore || satisfies(code, team: team)
		}

		switch result.kind {
		case .apple, .appStore, .none:
			result.notarization = .notApplicable
		case .developerID:
			// Without network access an app the system has not seen before cannot be confirmed, so a failure is not proof.
			result.notarization = result.status == .valid && satisfies(code, Self.notarizedRequirement) ? .notarized : .unknown
		case .development:
			result.notarization = .notNotarized
		case .other:
			result.notarization = .unknown
		}
		return result
	}

	/// Whether the bundle is an iPhone or iPad app, which macOS keeps inside a wrapper.
	private static func isWrappedIOSApp(at url: URL) -> Bool {
		FileManager.default.fileExists(atPath: url.appendingPathComponent("WrappedBundle").path)
	}

	/// Whether Apple issued the signing certificate to the team.
	private static func satisfies(_ code: SecStaticCode, team: String) -> Bool {
		// The team comes from the signature itself, so it must not be able to change the requirement.
		guard team.range(of: "^[A-Za-z0-9]+$", options: .regularExpression) != nil else { return false }
		return satisfies(code, "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"")
	}

	/// Whether the signature meets a requirement. Looks at the signature only, and never uses the network.
	private static func satisfies(_ code: SecStaticCode, _ requirementText: String) -> Bool {
		var requirement: SecRequirement?
		guard SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
		let flags: SecCSFlags = [SecCSFlags(rawValue: kSecCSBasicValidateOnly), .noNetworkAccess]
		return SecStaticCodeCheckValidityWithErrors(code, flags, requirement, nil) == errSecSuccess
	}

	/// The developer's name from a certificate subject such as "Developer ID Application: Name (TEAMID1234)".
	static func developerName(fromSubject subject: String) -> String? {
		var name = subject.trimmingCharacters(in: .whitespacesAndNewlines)
		if anonymousSubjects.contains(name) { return nil }
		if let separator = name.range(of: ": "), !name[..<separator.lowerBound].contains("(") {
			name = String(name[separator.upperBound...])
		}
		if let range = name.range(of: #" \([A-Z0-9]{10}\)$"#, options: .regularExpression) {
			name.removeSubrange(range)
		}
		name = name.trimmingCharacters(in: .whitespacesAndNewlines)
		return name.isEmpty ? nil : name
	}
}

// MARK: - Store

/// Reads signatures on a background queue and remembers them.
///
/// Validating a big app takes seconds, so requests nobody waits for any more are dropped before they start.
final class CodeSignatureStore: @unchecked Sendable {

	static let shared = CodeSignatureStore()

	/// Cancels a request. The completion is not called afterwards.
	final class Request {
		fileprivate let key: String
		fileprivate let id = UUID()
		fileprivate weak var store: CodeSignatureStore?

		fileprivate init(key: String, store: CodeSignatureStore) {
			self.key = key
			self.store = store
		}

		func cancel() { self.store?.cancel(self) }
	}

	private struct Waiter {
		let id: UUID
		let completion: @MainActor (CodeSignatureInfo) -> Void
	}

	private static let cacheLimit = 500

	private let reader: @Sendable (URL) -> CodeSignatureInfo
	private let queue = DispatchQueue(label: "CodeSignatureStore", qos: .utility)
	private let lock = NSLock()
	private var cache = [String: CodeSignatureInfo]()
	/// Requests that wait for a result. A key without waiters is stale.
	private var waiters = [String: [Waiter]]()

	init(reader: @escaping @Sendable (URL) -> CodeSignatureInfo = { CodeSignatureInfo.read(at: $0) }) {
		self.reader = reader
	}

	/// Forgets every cached result.
	func reset() {
		self.lock.lock()
		self.cache.removeAll()
		self.lock.unlock()
	}

	/// The cached result, if there is one.
	func cached(cacheKey: String) -> CodeSignatureInfo? {
		self.lock.lock()
		defer { self.lock.unlock() }
		return self.cache[cacheKey]
	}

	/// Delivers the signature of the app at `url`. A cached result is delivered right away.
	/// Several requests for the same key share one read. Cancel the returned request when the result is not needed any more.
	@MainActor @discardableResult
	func signature(for url: URL, cacheKey: String, completion: @escaping @MainActor (CodeSignatureInfo) -> Void) -> Request? {
		self.lock.lock()
		if let hit = self.cache[cacheKey] {
			self.lock.unlock()
			completion(hit)
			return nil
		}
		let request = Request(key: cacheKey, store: self)
		let isFirst = self.waiters[cacheKey, default: []].isEmpty
		self.waiters[cacheKey, default: []].append(Waiter(id: request.id, completion: completion))
		self.lock.unlock()

		if isFirst {
			self.queue.async { [self] in self.run(url: url, key: cacheKey) }
		}
		return request
	}

	private func cancel(_ request: Request) {
		self.lock.lock()
		self.waiters[request.key]?.removeAll { $0.id == request.id }
		if self.waiters[request.key]?.isEmpty == true { self.waiters[request.key] = nil }
		self.lock.unlock()
	}

	private func run(url: URL, key: String) {
		self.lock.lock()
		let isWanted = self.waiters[key]?.isEmpty == false
		self.lock.unlock()
		guard isWanted else { return }

		// A cancelled request for the same key can leave a second job behind.
		let info = self.cached(cacheKey: key) ?? self.reader(url)

		self.lock.lock()
		if self.cache.count >= Self.cacheLimit { self.cache.removeAll() }
		self.cache[key] = info
		let completions = self.waiters.removeValue(forKey: key) ?? []
		self.lock.unlock()

		guard !completions.isEmpty else { return }
		Task { @MainActor in
			for waiter in completions { waiter.completion(info) }
		}
	}
}
