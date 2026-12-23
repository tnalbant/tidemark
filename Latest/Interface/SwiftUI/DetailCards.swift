//
//  DetailCards.swift
//  Latest
//

import SwiftUI

/// One line about the signature of an app. The details below it have the rest.
enum TrustSummary: Equatable {
	case checking
	/// Apple vouches for the app.
	case verified(String)
	/// Nothing is wrong, but Apple does not vouch for the app either.
	case neutral(String)
	case warning(String)

	init?(_ signature: CodeSignatureInfo?, isLoading: Bool) {
		guard let signature else {
			guard isLoading else { return nil }
			self = .checking
			return
		}
		switch signature.status {
		case .invalid:
			self = .warning(NSLocalizedString("TrustInvalid", value: "Signature invalid", comment: "Summary of an app whose code signature is damaged."))
		case .unsigned:
			self = .warning(NSLocalizedString("SignatureUnsigned", value: "Not signed", comment: "Signature value for an app without a code signature."))
		case .adHoc:
			self = .neutral(NSLocalizedString("TrustAdHoc", value: "No developer certificate", comment: "Summary of an app signed without a developer certificate."))
		case .valid:
			self = Self.valid(signature)
		}
	}

	private static func valid(_ signature: CodeSignatureInfo) -> TrustSummary {
		switch signature.kind {
		case .apple:
			return .verified(NSLocalizedString("NotarizationApple", value: "Apple software", comment: "Notarization value for software that is part of macOS."))
		case .appStore:
			return .verified(NSLocalizedString("NotarizationAppStore", value: "Reviewed by the Mac App Store", comment: "Notarization value for apps distributed through the Mac App Store."))
		default:
			break
		}
		switch signature.notarization {
		case .notarized:
			return .verified(NSLocalizedString("TrustNotarized", value: "Signature valid, notarized by Apple", comment: "Summary of an app that is signed and notarized."))
		case .notNotarized:
			return .warning(NSLocalizedString("NotarizationNotNotarized", value: "Not notarized", comment: "Notarization value for apps Apple has not notarized."))
		case .unknown:
			return .neutral(NSLocalizedString("TrustNotarizationUnknown", value: "Signature valid, notarization not confirmed", comment: "Summary of a signed app whose notarization could not be checked."))
		case .notApplicable:
			return .neutral(NSLocalizedString("TrustSigned", value: "Signature valid", comment: "Summary of an app that is signed, but not by a developer Apple knows."))
		}
	}

	var text: String {
		switch self {
		case .checking: NSLocalizedString("SignatureChecking", value: "Checking…", comment: "Shown while the code signature of an app is being checked.")
		case .verified(let text), .neutral(let text), .warning(let text): text
		}
	}
}

/// The symbol in front of a trust summary.
struct TrustSymbol: View {
	let trust: TrustSummary?

	var body: some View {
		Group {
			switch self.trust {
			case .checking:
				ProgressView().controlSize(.small)
			case .verified:
				Image(systemName: "checkmark.seal.fill").foregroundStyle(Color(nsColor: Theme.Color.accentText))
			case .warning:
				Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Theme.Color.warningText))
			case .neutral, nil:
				Image(systemName: "info.circle").foregroundStyle(.secondary)
			}
		}
		.frame(width: 18)
		.accessibilityHidden(true)
	}
}

/// Release notes that start short, so what follows them stays within reach.
struct ReleaseNotesCard: View {
	let text: NSAttributedString
	@State private var isExpanded = false
	@State private var fullHeight: CGFloat = 0

	/// How much of long notes is shown at first.
	static let collapsedHeight: CGFloat = 300

	/// The height notes are shown with. Notes that are only a little longer than the limit are shown whole.
	static func shownHeight(of fullHeight: CGFloat, isExpanded: Bool) -> CGFloat {
		return isExpanded || fullHeight <= Self.collapsedHeight * 1.3 ? fullHeight : Self.collapsedHeight
	}

	private var isLong: Bool { Self.shownHeight(of: self.fullHeight, isExpanded: false) < self.fullHeight }

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			ReleaseNotesTextView(text: self.text, shownHeight: { [isExpanded] in Self.shownHeight(of: $0, isExpanded: isExpanded) }, onFullHeight: { self.fullHeight = $0 })
				.overlay(alignment: .bottom) {
					if self.isLong && !self.isExpanded {
						let card = Color(nsColor: Theme.Color.card)
						LinearGradient(colors: [card.opacity(0), card], startPoint: .top, endPoint: .bottom)
							.frame(height: 56)
							.allowsHitTesting(false)
					}
				}
			if self.isLong {
				Button(self.isExpanded ? NSLocalizedString("ShowLessAction", value: "Show Less", comment: "Button that shortens long release notes again.") : NSLocalizedString("ShowMoreAction", value: "Show More", comment: "Button that shows the rest of long release notes.")) { self.isExpanded.toggle() }
					.buttonStyle(.plain)
					.fontWeight(.semibold)
					.foregroundStyle(Color(nsColor: Theme.Color.accentText))
			}
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
	}
}
