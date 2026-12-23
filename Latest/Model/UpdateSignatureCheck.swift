//
//  UpdateSignatureCheck.swift
//  Latest
//

import Foundation

/// The result of comparing the signature of an update with the one of the installed app.
enum UpdateSignatureVerdict: Equatable {
	case passed(teamIdentifier: String)
	/// Installed app signed by one team, the update by another (or by none).
	case teamChanged(installed: String, candidate: String?, candidateDeveloper: String?)
	/// Installed app has a Team ID, the update is unsigned or ad hoc signed.
	case candidateUnsigned(installed: String)
	/// The update names the team of the installed app, but its certificate does not prove it.
	case candidateUnverified(installed: String)
	/// Installed app has a Team ID, the update's signature is broken.
	case candidateInvalid(installed: String)
	/// The installed app has no Team ID (unsigned / ad hoc), so there is nothing to compare with.
	case notComparable
	/// The update could not be inspected (no download URL, package installer, unknown archive, download/extract failed).
	/// The reason is for the log only and is not shown.
	case unverifiable(reason: String)

	/// Whether the update must not be installed.
	var blocksInstall: Bool {
		switch self {
		case .teamChanged, .candidateUnsigned, .candidateUnverified, .candidateInvalid: true
		case .passed, .notComparable, .unverifiable: false
		}
	}

	/// Whether an update may be installed without the user asking for it.
	var allowsAutomaticInstall: Bool {
		if case .passed = self { return true }
		return false
	}

	/// A short description for the log. Contains no paths.
	var logDescription: String {
		switch self {
		case .passed(let team): "signature check passed (team \(team))"
		case .teamChanged(let installed, let candidate, _): "team changed from \(installed) to \(candidate ?? "none")"
		case .candidateUnsigned(let installed): "update is unsigned, installed app is signed by team \(installed)"
		case .candidateUnverified(let installed): "update claims team \(installed), but its certificate does not prove it"
		case .candidateInvalid(let installed): "update signature is invalid, installed app is signed by team \(installed)"
		case .notComparable: "installed app has no team, nothing to compare"
		case .unverifiable(let reason): "update could not be verified: \(reason)"
		}
	}

	/// The localized explanation shown to the user. `nil` if the verdict does not block the update.
	var blockedMessage: String? {
		switch self {
		case .teamChanged(let installed, let candidate, let developer):
			let candidateText: String
			if let candidate, !candidate.isEmpty {
				if let developer, !developer.isEmpty { candidateText = "\(developer) (\(candidate))" } else { candidateText = candidate }
			} else {
				candidateText = NSLocalizedString("UpdateBlockedNoTeam", value: "no developer", comment: "Used in place of a developer name when an update is not signed by any developer.")
			}
			return String(format: NSLocalizedString("UpdateBlockedTeamChanged", value: "The new version is signed by a different developer (%1$@) than the installed one (%2$@). Tidemark did not install it. If you trust the change, update the app yourself.", comment: "Shown when an update was blocked because its developer changed. Parameters: developer of the new version, developer of the installed version."), candidateText, installed)
		case .candidateUnsigned(let installed):
			return String(format: NSLocalizedString("UpdateBlockedUnsigned", value: "The new version is not signed by a developer, but the installed one is (%@). Tidemark did not install it.", comment: "Shown when an update was blocked because it is unsigned. The parameter is the developer of the installed version."), installed)
		case .candidateUnverified(let installed):
			return String(format: NSLocalizedString("UpdateBlockedUnverified", value: "The new version claims to be from the same developer (%@), but its certificate does not prove it. Tidemark did not install it.", comment: "Shown when an update was blocked because it names the developer of the installed app without a certificate from Apple. The parameter is the developer of the installed version."), installed)
		case .candidateInvalid:
			return NSLocalizedString("UpdateBlockedInvalid", value: "The signature of the new version is broken. Tidemark did not install it.", comment: "Shown when an update was blocked because its signature is broken.")
		case .passed, .notComparable, .unverifiable:
			return nil
		}
	}

	/// The error the operation finishes with when the update is blocked. `nil` if the verdict does not block.
	func blockedError(appName: String) -> LatestError? {
		guard let message = self.blockedMessage else { return nil }
		return .custom(title: String(format: NSLocalizedString("UpdateBlockedTitle", value: "%@ was not updated", comment: "Title shown when an update was blocked because of its signature. The parameter is the app name."), appName), description: message)
	}
}

/// What the user is told when an update was blocked.
struct UpdateBlockedNotice: Equatable {
	let appName: String
	let message: String
}

extension Notification.Name {

	/// Posted on the main queue when an update was not installed because of its signature.
	///
	/// The notification object is an `UpdateBlockedNotice`.
	static let updateBlockedBySignature = Notification.Name("LatestUpdateBlockedBySignature")

}

enum UpdateSignatureCheck {

	/// Compares the signature of the update with the one of the installed app. Only the Team ID of the installed app
	/// matters, not its validity: an app that modified itself can fail validation but still names its team.
	/// The team of the update has to be proven by its certificate, because anyone can write any team into a signature.
	static func evaluate(installed: CodeSignatureInfo, candidate: CodeSignatureInfo?) -> UpdateSignatureVerdict {
		guard let candidate else { return .unverifiable(reason: "no signature to compare") }
		guard let installedTeam = installed.teamIdentifier, !installedTeam.isEmpty else { return .notComparable }

		switch candidate.status {
		case .unsigned, .adHoc: return .candidateUnsigned(installed: installedTeam)
		case .invalid: return .candidateInvalid(installed: installedTeam)
		case .valid: break
		}

		let candidateTeam = candidate.teamIdentifier.flatMap { $0.isEmpty ? nil : $0 }
		guard candidateTeam == installedTeam else {
			return .teamChanged(installed: installedTeam, candidate: candidateTeam, candidateDeveloper: candidate.developerName)
		}
		guard candidate.isTeamVerified else { return .candidateUnverified(installed: installedTeam) }
		return .passed(teamIdentifier: installedTeam)
	}

}
