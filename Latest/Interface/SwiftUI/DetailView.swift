//
//  DetailView.swift
//  Latest
//

import SwiftUI

/// The short statement about an app's version.
enum VersionStatus {
	static func note(for app: App) -> String {
		if app.updateAvailable {
			return NSLocalizedString("NewVersionReady", value: "New version ready", comment: "Note in the version card when an update is available.")
		}
		if app.remoteVersion != nil {
			return NSLocalizedString("VersionCurrent", value: "Up to date", comment: "Note in the version card when the installed app is current.")
		}
		if let error = app.error, !UpdateCheckCoordinator.isExpectedNonResult(error) {
			return NSLocalizedString("VersionCheckFailed", value: "Could not check", comment: "Note in the version card when the update check for the app failed.")
		}
		switch app.catalogHint?.comparison(with: app.version) {
		case .outdated:
			return NSLocalizedString("VersionProbablyOutdated", value: "Probably outdated", comment: "Status of an app Tidemark cannot check, but whose version in the Homebrew catalog is newer.")
		case .current:
			return NSLocalizedString("VersionCurrentInCatalog", value: "Up to date according to the Homebrew catalog", comment: "Status of an app Tidemark cannot check, but whose version matches the Homebrew catalog.")
		case .unknown, nil:
			break
		}
		return NSLocalizedString("VersionNotChecked", value: "Not checked", comment: "Note in the version card for apps Latest cannot check, e.g. Mac App Store apps.")
	}
}

struct DetailView: View {
	let model: DetailModel
	@State private var showsSupportInfo = false

	var body: some View {
		Group {
			if let app = self.model.app {
				ScrollView {
					VStack(alignment: .leading, spacing: 20) {
						self.header(app)
						self.catalogCard(app)
						self.information(app)
						if AutoInstaller.isEligibleSource(app) {
							AutoInstallToggle(bundleIdentifier: app.bundleIdentifier)
								.id(app.bundleIdentifier)
						}
						if app.source == .appStore {
							AppStoreAutoUpdateCard()
						}
						self.adoptionCard(app)
						self.notes(for: app)
						self.releaseNotes
					}
					.padding(24)
					.frame(maxWidth: 760, alignment: .leading)
					.frame(maxWidth: .infinity)
				}
				.id(app.identifier)
			} else if let multiple = self.model.multipleSelection {
				self.multipleSelection(multiple)
			} else {
				ContentUnavailableView(
					NSLocalizedString("NoAppSelectedTitle", comment: "Title of release notes empty state"),
					systemImage: "square.stack",
					description: Text(NSLocalizedString("NoAppSelectedDescription", comment: "Description of release notes empty state"))
				)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Color(nsColor: Theme.Color.windowBackground))
		.tint(Color(nsColor: Theme.Color.accent))
	}

	// MARK: - Homebrew

	/// The card telling what the Homebrew catalog has, for an app that is probably outdated.
	@ViewBuilder private func catalogCard(_ app: App) -> some View {
		if let version = app.catalogVersion, let hint = app.catalogHint {
			HStack(alignment: .center, spacing: 12) {
				Text(String(format: NSLocalizedString("CatalogCardText", value: "The Homebrew catalog lists version %1$@, you have %2$@. Tidemark cannot check this app itself: open it and look for its own update, or get the new version from its website.", comment: "Text of the card for an app that is probably outdated. The first placeholder is the version in the catalog, the second the installed version."), version, app.version.versionNumber ?? app.version.buildNumber ?? ""))
					.font(.system(size: 12))
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
				Spacer(minLength: 8)
				if let homepage = hint.homepage {
					Button(NSLocalizedString("CatalogOpenWebsite", value: "Open Website", comment: "Button that opens the website of an app that is probably outdated.")) { NSWorkspace.shared.open(homepage) }
						.buttonStyle(.glass)
						.help(homepage.host() ?? homepage.absoluteString)
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 11)
			.frame(maxWidth: .infinity, alignment: .leading)
			.card()
		}
	}

	/// The card offering to hand the app over to Homebrew.
	@ViewBuilder private func adoptionCard(_ app: App) -> some View {
		if let adoption = self.model.adoption {
			HomebrewAdoptCard(model: adoption, appName: app.name)
		}
	}

	// MARK: - Multiple selection

	private func multipleSelection(_ multiple: DetailModel.MultipleSelection) -> some View {
		VStack(spacing: 14) {
			Image(systemName: "square.stack.3d.up")
				.font(.system(size: 44))
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			Text(String(format: NSLocalizedString("MultipleAppsSelected", value: "%d apps selected", comment: "Title of the detail column when several apps are selected. The placeholder is the number of apps."), multiple.count))
				.font(.title2.weight(.semibold))
			if multiple.updatableCount > 0 {
				Button { self.model.onUpdateSelected?() } label: {
					Text(String(format: NSLocalizedString("UpdateSelectedCount", value: "Update Selected (%d)", comment: "Button that updates only the selected apps. The placeholder is the number of apps that can be updated."), multiple.updatableCount))
						.font(.system(size: 14, weight: .bold))
						.foregroundStyle(Color(nsColor: Theme.Color.onAccent))
						.padding(.horizontal, 26)
						.padding(.vertical, 8)
						.background(Color(nsColor: Theme.Color.accent), in: .capsule)
						.contentShape(.capsule)
				}
				.buttonStyle(.plain)
				.help(NSLocalizedString("UpdateSelectedToolTip", value: "Update only the selected apps", comment: "Tool tip of the button that updates only the selected apps."))
			}
			if multiple.updatableCount == 0 {
				Text(NSLocalizedString("SelectedNoneUpdatableNote", value: "Tidemark can't install an update for any of these.", comment: "Note under the selection summary when none of the selected apps has an update Tidemark can install."))
					.font(.callout)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
			} else if multiple.count > multiple.updatableCount {
				Text(String(format: NSLocalizedString("SelectedNotUpdatableNote", value: "%d of them have no update Tidemark can install.", comment: "Note under the selection summary. The placeholder is the number of selected apps without an update Tidemark can install."), multiple.count - multiple.updatableCount))
					.font(.callout)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
			}
		}
		.padding(24)
	}

	// MARK: - Header

	private func header(_ app: App) -> some View {
		HStack(alignment: .center, spacing: 16) {
			AppIconView(app: app, size: 80)
			VStack(alignment: .leading, spacing: 6) {
				Text(app.name)
					.font(.system(size: 28, weight: .bold))
					.lineLimit(2)
					.truncationMode(.middle)
					.textSelection(.enabled)
					.help(app.name)
					.accessibilityAddTraits(.isHeader)
				if app.source != .vendor, let name = app.source.badgeName {
					Text(name)
						.font(.system(size: 11, weight: .medium))
						.foregroundStyle(.secondary)
						.padding(.horizontal, 9)
						.padding(.vertical, 3)
						.background(.quaternary.opacity(0.6), in: .capsule)
						.fixedSize()
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			VStack(alignment: .trailing, spacing: 5) {
				ActionButton(app: app, prominent: true)
					.id(app.identifier)
				self.snoozeControl(app)
				if app.updateAvailable, let updater = app.externalUpdaterName {
					Text(String(format: NSLocalizedString("ExternalUpdateActionWithAppName", comment: "An explanatory text indicating where the update will be performed. The placeholder will be filled with the name of the external updater (App Store, App Name). The text will appear below the Update button, so that it reads: \"Update in XY\""), updater))
						.font(.system(size: 11))
						.foregroundStyle(.secondary)
						.multilineTextAlignment(.trailing)
						.frame(maxWidth: 170, alignment: .trailing)
				}
			}
		}
	}

	/// The menu that snoozes a pending update, or the button that cancels a snooze.
	@ViewBuilder private func snoozeControl(_ app: App) -> some View {
		if app.canSnooze {
			Menu(SnoozeText.snooze) {
				ForEach(SnoozedUpdates.Duration.allCases, id: \.self) { duration in
					Button(duration.title) { SnoozedUpdates.snooze(app.bundleIdentifier, until: duration.end()) }
				}
			}
			.menuStyle(.borderlessButton)
			.fixedSize()
			.font(.system(size: 12))
			.help(NSLocalizedString("SnoozeHelp", value: "Hide this update for a while. It comes back by itself.", comment: "Tool tip of the Snooze menu in the detail column."))
		} else if app.updateAvailable, !app.isIgnored, app.isSnoozed {
			Button(SnoozeText.cancel) { SnoozedUpdates.cancel(app.bundleIdentifier) }
				.buttonStyle(.plain)
				.font(.system(size: 12))
				.foregroundStyle(Color(nsColor: Theme.Color.accentText))
		}
	}

	// MARK: - Information

	private func information(_ app: App) -> some View {
		let settings = AppListSettings.shared
		return VStack(spacing: 0) {
			if let version = app.localizedVersionInformation?.compact(updateAvailable: app.updateAvailable) {
				self.informationRow(NSLocalizedString("DetailVersionLabel", value: "Version", comment: "Label of the version row.")) {
					Text(version).monospacedDigit().textSelection(.enabled)
				}
				Divider().padding(.leading, 16)
			}
			self.informationRow(NSLocalizedString("DetailStatusLabel", value: "Status", comment: "Label of the update status row.")) {
				Text(VersionStatus.note(for: app))
					.foregroundStyle(app.updateAvailable ? Color(nsColor: Theme.Color.accentText) : .secondary)
					.help(app.error?.localizedDescription ?? "")
			}
			if let error = app.error as? LatestError, error.isGitHubError, let reason = error.failureReason {
				Divider().padding(.leading, 16)
				self.informationRow(error.localizedDescription) {
					Text(reason).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
				}
			} else if app.checkFailed, let error = app.error {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailCheckErrorLabel", value: "Reason", comment: "Label of the row explaining why an app could not be checked for updates.")) {
					Text((error as? LatestError)?.failureReason ?? error.localizedDescription).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
				}
			}
			if app.updateAvailable, !app.isIgnored, let until = app.snoozedUntil {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailSnoozedUntilLabel", value: "Snoozed until", comment: "Label of the row showing when a snoozed update comes back.")) {
					Text(until.formatted(date: .long, time: .omitted))
				}
			}
			if let date = app.latestUpdateDate {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("ReleaseDateTooltip", value: "Release date", comment: "Tooltip for a date supplied by the update source.")) {
					Text(date.formatted(date: .long, time: .omitted))
				}
			}
			if let entry = self.model.lastUpdate {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailLastUpdateLabel", value: "Last update", comment: "Label of the row showing the last update Tidemark installed for the app.")) {
					Text("\(entry.compactVersions) · \(entry.method.title) · \(entry.date.formatted(date: .abbreviated, time: .omitted))")
						.monospacedDigit()
						.textSelection(.enabled)
				}
			}
			if app.architecture != .unknown {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailArchitectureLabel", value: "Architecture", comment: "Label of the row showing which processors the app supports.")) {
					self.architectureValue(app.architecture)
				}
			}
			self.signatureRows
			if settings.includeUnsupportedApps || settings.includeAppsWithLimitedSupport {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailSupportLabel", value: "Support", comment: "Label of the support status row.")) {
					Button { self.showsSupportInfo = true } label: {
						HStack(spacing: 5) {
							Image(nsImage: app.source.supportState.statusImage).accessibilityHidden(true)
							Text(app.source.supportState.compactLabel)
							Image(systemName: "info.circle").accessibilityHidden(true)
						}
						.foregroundStyle(.secondary)
						.contentShape(.rect)
					}
					.buttonStyle(.plain)
					.accessibilityHint(NSLocalizedString("DetailSupportHint", value: "Shows what Tidemark can do for this app", comment: "Accessibility hint of the support status button in the details. It opens an explanation."))
					.popover(isPresented: self.$showsSupportInfo, arrowEdge: .bottom) {
						SupportInfoView(state: app.source.supportState)
					}
				}
			}
			if ManualSources.canAddSource(for: app.bundle.source) {
				Divider().padding(.leading, 16)
				ManualSourceRow(app: app)
					.id(app.bundleIdentifier)
			}
		}
		.card()
	}

	/// The developer, signature and notarization rows.
	///
	/// While the signature is read, all three rows are already there, so the content below does not move
	/// when the answer arrives. Most apps are signed and notarized and keep all three.
	@ViewBuilder private var signatureRows: some View {
		if self.model.isLoadingSignature {
			let checking = NSLocalizedString("SignatureChecking", value: "Checking…", comment: "Shown while the code signature of an app is being checked.")
			Divider().padding(.leading, 16)
			self.informationRow(NSLocalizedString("DetailDeveloperLabel", value: "Developer", comment: "Label of the row showing who signed the app.")) {
				Text("—").foregroundStyle(.tertiary).accessibilityLabel(checking)
			}
			Divider().padding(.leading, 16)
			self.informationRow(NSLocalizedString("DetailSignatureLabel", value: "Signature", comment: "Label of the row showing whether the app's code signature is valid.")) {
				HStack(spacing: 6) {
					ProgressView().controlSize(.small)
					Text(checking)
				}
				.accessibilityElement(children: .combine)
			}
			Divider().padding(.leading, 16)
			self.informationRow(NSLocalizedString("DetailNotarizationLabel", value: "Apple notarization", comment: "Label of the row showing whether Apple notarized the app.")) {
				Text("—").foregroundStyle(.tertiary).accessibilityLabel(checking)
			}
		} else if let signature = self.model.signature {
			if signature.status != .unsigned {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailDeveloperLabel", value: "Developer", comment: "Label of the row showing who signed the app.")) {
					self.developerValue(signature)
				}
			}
			Divider().padding(.leading, 16)
			self.informationRow(NSLocalizedString("DetailSignatureLabel", value: "Signature", comment: "Label of the row showing whether the app's code signature is valid.")) {
				self.signatureValue(signature.status)
			}
			if let text = self.notarizationText(signature) {
				Divider().padding(.leading, 16)
				self.informationRow(NSLocalizedString("DetailNotarizationLabel", value: "Apple notarization", comment: "Label of the row showing whether Apple notarized the app.")) {
					self.warningAware(text.0, isWarning: text.1)
				}
			}
		}
	}

	private func developerValue(_ signature: CodeSignatureInfo) -> some View {
		HStack(spacing: 4) {
			if let name = signature.developerName {
				Text(name).textSelection(.enabled)
				if let team = signature.teamIdentifier {
					Text("(\(team))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary).textSelection(.enabled)
				}
			} else if let team = signature.teamIdentifier {
				Text(team).monospacedDigit().textSelection(.enabled)
			} else {
				Text("—").accessibilityLabel(NSLocalizedString("DeveloperUnknown", value: "Unknown", comment: "Spoken value of the developer row when the app does not say who signed it."))
			}
		}
	}

	@ViewBuilder private func signatureValue(_ status: CodeSignatureInfo.Status) -> some View {
		switch status {
		case .valid:
			Text(NSLocalizedString("SignatureValid", value: "Valid", comment: "Signature value for an app whose code signature is intact."))
		case .invalid:
			self.warningAware(NSLocalizedString("SignatureInvalid", value: "Invalid", comment: "Signature value for an app whose code signature fails validation."), isWarning: true)
		case .adHoc:
			Text(NSLocalizedString("SignatureAdHoc", value: "Ad hoc (no developer certificate)", comment: "Signature value for an app signed without a developer certificate."))
		case .unsigned:
			self.warningAware(NSLocalizedString("SignatureUnsigned", value: "Not signed", comment: "Signature value for an app without a code signature."), isWarning: true)
		}
	}

	/// The notarization text and whether it is a warning. `nil` hides the row.
	private func notarizationText(_ signature: CodeSignatureInfo) -> (String, Bool)? {
		guard signature.status != .unsigned, signature.status != .adHoc else { return nil }
		switch signature.kind {
		case .apple:
			return (NSLocalizedString("NotarizationApple", value: "Apple software", comment: "Notarization value for software that is part of macOS."), false)
		case .appStore:
			return (NSLocalizedString("NotarizationAppStore", value: "Reviewed by the Mac App Store", comment: "Notarization value for apps distributed through the Mac App Store."), false)
		default:
			break
		}
		switch signature.notarization {
		case .notarized:
			return (NSLocalizedString("NotarizationNotarized", value: "Notarized by Apple", comment: "Notarization value for apps Apple has notarized."), false)
		case .notNotarized:
			return (NSLocalizedString("NotarizationNotNotarized", value: "Not notarized", comment: "Notarization value for apps Apple has not notarized."), true)
		case .unknown:
			return (NSLocalizedString("NotarizationUnknown", value: "Could not be verified offline", comment: "Notarization value when the check needs an internet connection."), false)
		case .notApplicable:
			return nil
		}
	}

	@ViewBuilder private func warningAware(_ text: String, isWarning: Bool) -> some View {
		if isWarning {
			HStack(spacing: 5) {
				Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Theme.Color.warningText)).accessibilityHidden(true)
				Text(text)
			}
		} else {
			Text(text)
		}
	}

	@ViewBuilder private func architectureValue(_ architecture: ArchitectureSupport) -> some View {
		switch architecture {
		case .appleSilicon:
			Text(NSLocalizedString("ArchitectureAppleSilicon", value: "Apple Silicon", comment: "Architecture value for apps built for Apple silicon."))
		case .universal:
			Text(NSLocalizedString("ArchitectureUniversal", value: "Universal (Apple Silicon + Intel)", comment: "Architecture value for apps built for both Apple silicon and Intel."))
		case .intelOnly:
			HStack(spacing: 5) {
				Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(nsColor: Theme.Color.warningText)).accessibilityHidden(true)
				Text(NSLocalizedString("ArchitectureIntelOnly", value: "Intel only", comment: "Architecture value for apps built only for Intel Macs."))
			}
		case .unknown:
			EmptyView()
		}
	}

	/// Warning notes about the app, shown below the information card.
	@ViewBuilder private func notes(for app: App) -> some View {
		if app.isIntelOnly {
			self.noteCard(NSLocalizedString("IntelOnlyWarning", value: "This app is built only for Intel Macs and runs through Rosetta on Apple silicon. Apple has said Rosetta will stay available for all apps only through macOS 27; after that it remains just for some older games. Look for an Apple silicon version or an alternative.", comment: "Warning shown in the detail pane for apps built only for Intel Macs."))
		}
		if let years = app.mayBeAbandonedYears {
			self.noteCard(String(format: NSLocalizedString("MayBeAbandonedNote", value: "No new version in over %d years — the developer may have stopped working on this app.", comment: "Note shown when the newest known release is old. The placeholder is the number of years."), years))
		}
	}

	private func noteCard(_ text: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 8) {
			Image(systemName: "exclamationmark.triangle.fill")
				.foregroundStyle(Color(nsColor: Theme.Color.warningText))
				.accessibilityHidden(true)
			Text(text)
				.font(.system(size: 12))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 0)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 11)
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
	}

	private func informationRow(_ title: String, @ViewBuilder value: () -> some View) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 12) {
			Text(title)
			Spacer(minLength: 8)
			value()
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.trailing)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 11)
	}

	// MARK: - Release Notes

	@ViewBuilder private var releaseNotes: some View {
		switch self.model.notes {
		case .none:
			EmptyView()
		case .loading:
			ProgressView(Bundle.main.localizedString(forKey: "iLi-Yb-UfX.title", value: "Loading Release Notes", table: "Main"))
				.controlSize(.small)
				.frame(maxWidth: .infinity)
				.padding(.vertical, 32)
		case .notes(let text, let isGeneric):
			VStack(alignment: .leading, spacing: 10) {
				HStack {
					Text(NSLocalizedString("WhatsNewTitle", value: "What’s New", comment: "Title above the release notes."))
						.font(.system(size: 19, weight: .bold))
						.accessibilityAddTraits(.isHeader)
					Spacer()
					if isGeneric {
						Text(NSLocalizedString("GeneralChangelogBadge", value: "General changelog", comment: "Badge shown when release notes come from a general changelog."))
							.font(.system(size: 11, weight: .medium))
							.foregroundStyle(Color(nsColor: Theme.Color.accentText))
							.padding(.horizontal, 9)
							.padding(.vertical, 3)
							.background(Color(nsColor: Theme.Color.accentSoft), in: .capsule)
					}
				}
				.padding(.horizontal, 4)
				ReleaseNotesTextView(text: text)
					.padding(16)
					.clipped()
					.card()
			}
		case .failed(let error, let url):
			VStack(spacing: 8) {
				let localized = error as? LocalizedError
				Text(localized?.failureReason != nil ? error.localizedDescription : Bundle.main.localizedString(forKey: "Cm3-IX-Kw4.title", value: "Failed to load the release notes!", table: "Main"))
					.font(.system(size: 15, weight: .semibold))
				Text(localized?.failureReason ?? error.localizedDescription)
					.foregroundStyle(.secondary)
				if let url {
					HStack {
						Button(NSLocalizedString("RetryScanAction", value: "Try Again", comment: "Button that retries a failed or partial update check.")) { self.model.retry() }
						Button(NSLocalizedString("OpenInBrowserAction", value: "Open in Browser", comment: "Button that opens the release notes page in the default browser.")) { NSWorkspace.shared.open(url) }
					}
					.buttonStyle(.glass)
					.padding(.top, 6)
				}
			}
			.multilineTextAlignment(.center)
			.padding(24)
			.frame(maxWidth: .infinity)
			.card()
		}
	}
}

extension View {
	/// The grouped card surface.
	func card() -> some View {
		self.background(Color(nsColor: Theme.Color.surface), in: .rect(cornerRadius: Theme.Radius.card))
	}
}

/// Explains what a support state means.
struct SupportInfoView: View {
	let state: App.Source.SupportState

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 6) {
				Image(nsImage: self.state.statusImage).accessibilityHidden(true)
				Text(self.state.label).font(.headline)
			}
			Text(self.explanation)
				.fixedSize(horizontal: false, vertical: true)
			if case .full = self.state {
				Button(Bundle.main.localizedString(forKey: "pNJ-Hl-Qxz.title", value: "Report Issue…", table: "Main")) {
					NSWorkspace.shared.open(URL(string: "https://github.com/tnalbant/tidemark/issues")!)
				}
			}
		}
		.padding(16)
		.frame(width: 300, alignment: .leading)
	}

	private var explanation: String {
		switch self.state {
		case .none: NSLocalizedString("NoSupportDescription", comment: "Description for apps without support.")
		case .limited: NSLocalizedString("LimitedSupportDescription", comment: "Description for apps with limited support.")
		case .full: NSLocalizedString("FullSupportDescription", comment: "Description for apps with full support.")
		}
	}
}

/// Offers to hand an app over to Homebrew, and shows how that goes.
private struct HomebrewAdoptCard: View {
	@Bindable var model: HomebrewAdoptModel
	let appName: String

	var body: some View {
		Group {
			if let token = self.model.token {
				HStack(alignment: .center, spacing: 12) {
					if self.model.isRunning {
						ProgressView().controlSize(.small)
						Text(NSLocalizedString("HomebrewAdoptRunning", value: "Handing over to Homebrew…", comment: "Shown while an app is being handed over to Homebrew."))
							.font(.system(size: 12))
							.foregroundStyle(.secondary)
						Spacer(minLength: 0)
					} else {
						Text(String(format: NSLocalizedString("HomebrewAdoptCardText", value: "Homebrew has a cask for this app (“%@”). Hand it over to let Tidemark update it through Homebrew.", comment: "Text of the card offering to hand an app over to Homebrew. The placeholder is the cask token."), token))
							.font(.system(size: 12))
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
						Spacer(minLength: 8)
					}
					Button(NSLocalizedString("HomebrewAdoptAction", value: "Hand Over to Homebrew…", comment: "Button that hands an app over to Homebrew.")) { self.model.requestHandOver() }
						.buttonStyle(.glass)
						.disabled(self.model.isRunning || self.model.isBusy)
						.accessibilityLabel(String(format: NSLocalizedString("HomebrewAdoptConfirmTitle", value: "Hand over %@ to Homebrew?", comment: "Title of the alert asking whether to hand an app over to Homebrew. The placeholder is the app name."), self.appName))
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 11)
				.frame(maxWidth: .infinity, alignment: .leading)
				.card()
			} else if let name = self.model.handedOverAppName {
				Text(String(format: NSLocalizedString("HomebrewAdoptDone", value: "Homebrew now manages %@.", comment: "Shown after an app was handed over to Homebrew. The placeholder is the app name."), name))
					.font(.system(size: 12))
					.foregroundStyle(.secondary)
					.padding(.horizontal, 4)
			}
		}
		.alert(String(format: NSLocalizedString("HomebrewAdoptConfirmTitle", value: "Hand over %@ to Homebrew?", comment: "Title of the alert asking whether to hand an app over to Homebrew. The placeholder is the app name."), self.appName), isPresented: self.$model.showsConfirmation) {
			Button(NSLocalizedString("HomebrewAdoptConfirmButton", value: "Hand Over", comment: "Confirm button of the alert asking whether to hand an app over to Homebrew.")) { self.model.confirm() }
			Button(NSLocalizedString("CancelAction", comment: "Cancel button in an update dialogue"), role: .cancel) {}
		} message: {
			Text(String(format: NSLocalizedString("HomebrewAdoptConfirmMessage", value: "Homebrew will manage %1$@ from now on. It keeps the installed app and never replaces it. If the installed version differs from the cask, Homebrew may refuse and nothing changes.\n\nCommand: brew install --cask --adopt %2$@", comment: "Message of the alert asking whether to hand an app over to Homebrew. %1$@ is the app name, %2$@ the cask token."), self.appName, self.model.token ?? ""))
		}
		.alert(self.failureTitle, isPresented: Binding(get: { self.model.failure != nil }, set: { if !$0 { self.model.failure = nil } })) {
			Button(NSLocalizedString("OKAction", value: "OK", comment: "Button that dismisses an alert."), role: .cancel) {}
		} message: {
			Text((self.model.failure as? LocalizedError)?.failureReason ?? "")
		}
	}

	private var failureTitle: String {
		self.model.failure?.localizedDescription ?? NSLocalizedString("HomebrewAdoptFailedError", value: "Homebrew could not take over this app", comment: "Error title when handing an app over to Homebrew failed.")
	}
}

/// The switch that lets Tidemark install the updates of one app by itself.
private struct AutoInstallToggle: View {
	let bundleIdentifier: String
	@State private var isOn = false
	@State private var checksAutomatically = true
	@State private var mode = AutoInstallSettings.Mode.off

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			Toggle(NSLocalizedString("AutoInstallToggle", value: "Install updates automatically", comment: "Toggle in the detail view that lets Tidemark install updates of this app by itself."), isOn: Binding(
				get: { self.isOn },
				set: { value in
					self.isOn = value
					AutoInstallSettings.setEnabled(value, for: self.bundleIdentifier)
				}
			))
			.disabled(self.mode == .off)
			if self.mode == .off {
				Text(NSLocalizedString("AutoInstallModeOffNote", value: "Automatic installs are off. Choose which apps are updated automatically in Settings > Automation.", comment: "Note below the disabled automatic install toggle when automatic installs are off for all apps."))
					.font(.caption)
					.foregroundStyle(Color(nsColor: Theme.Color.warningText))
			} else if self.mode == .all {
				Text(NSLocalizedString("AutoInstallModeAllNote", value: "All eligible apps are updated automatically. Turn this off to leave this app out.", comment: "Note below the automatic install toggle when every eligible app is updated automatically."))
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			Text(NSLocalizedString("AutoInstallNote", value: "Only when the developer's signature matches the installed app and a backup was made. Not during quiet hours or while the app is open.", comment: "Explanation below the automatic install toggle."))
				.font(.caption)
				.foregroundStyle(.secondary)
			if !self.checksAutomatically && self.mode != .off {
				Text(NSLocalizedString("AutoInstallNeedsChecks", value: "Turn on automatic update checks in Settings for this to work.", comment: "Added below the automatic install toggle when automatic update checks are off."))
					.font(.caption)
					.foregroundStyle(Color(nsColor: Theme.Color.warningText))
			}
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.onAppear { self.reload() }
		.onReceive(NotificationCenter.default.publisher(for: .autoInstallSettingsDidChange)) { _ in self.reload() }
		.onReceive(NotificationCenter.default.publisher(for: .automationSettingsDidChange)) { _ in self.reload() }
	}

	private func reload() {
		self.mode = AutoInstallSettings.mode
		self.isOn = AutoInstallSettings.isEnabled(for: self.bundleIdentifier)
		self.checksAutomatically = AutomationSettings.automaticallyChecksForUpdates
	}
}

/// Shows whether the App Store updates its apps by itself, and where to turn that on.
private struct AppStoreAutoUpdateCard: View {
	@State private var state = AppStoreAutoUpdate.State.unknown
	@State private var isManaged = false

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack(alignment: .firstTextBaseline) {
				Text(AppStoreAutoUpdate.title)
				Spacer(minLength: 8)
				Text(AppStoreAutoUpdate.valueText(for: self.state))
					.foregroundStyle(self.state == .on ? .secondary : Color(nsColor: Theme.Color.warningText))
			}
			Text(AppStoreAutoUpdate.noteText(for: self.state, isManaged: self.isManaged))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			if AppStoreAutoUpdate.offersToOpenAppStore(for: self.state, isManaged: self.isManaged) {
				Button(AppStoreAutoUpdate.openAppStoreTitle) { AppStoreAutoUpdate.openAppStore() }
					.controlSize(.small)
					.padding(.top, 2)
			}
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.accessibilityElement(children: .contain)
		.onAppear { self.reload() }
		// The user turns the setting on in the App Store and comes back.
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in self.reload() }
	}

	private func reload() {
		self.state = AppStoreAutoUpdate.state
		self.isManaged = AppStoreAutoUpdate.isManaged
	}
}

extension LatestError {
	/// Whether the error comes from checking a GitHub repository.
	var isGitHubError: Bool {
		switch self {
		case .githubRateLimited, .githubNoRelease, .githubUnreachable, .githubVersionUnusable: true
		default: false
		}
	}
}

/// The row that attaches a GitHub repository to an app, or shows and removes the one that is attached.
private struct ManualSourceRow: View {
	let app: App
	@State private var repository: GitHubRepository?
	@State private var showsSheet = false

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				if let repository = self.repository {
					Text(NSLocalizedString("ManualSourceLabel", value: "Source", comment: "Label of the row showing the GitHub repository attached to an app."))
					Spacer(minLength: 8)
					Link("\(App.Source.github.badgeName ?? "GitHub") · \(repository.slug)", destination: repository.pageURL)
						.textSelection(.enabled)
						.help(repository.pageURL.absoluteString)
					Button(NSLocalizedString("ManualSourceRemoveAction", value: "Remove Source", comment: "Button that removes the GitHub repository attached to an app.")) {
						ManualSources.set(nil, for: self.app.bundleIdentifier)
					}
					.buttonStyle(.glass)
					.accessibilityLabel(String(format: NSLocalizedString("ManualSourceRemoveAccessibility", value: "Remove GitHub source %@", comment: "Accessibility label of the button that removes the GitHub source. The placeholder is the repository as owner/repo."), repository.slug))
				} else {
					Text(NSLocalizedString("ManualSourceHelp", value: "Link a GitHub repository to check its releases for this app.", comment: "Help text next to the button that adds a GitHub source."))
						.font(.system(size: 12))
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
					Spacer(minLength: 8)
					Button(NSLocalizedString("ManualSourceAddAction", value: "Add Source…", comment: "Button that opens the sheet for attaching a GitHub repository to an app.")) { self.showsSheet = true }
						.buttonStyle(.glass)
						.accessibilityLabel(String(format: NSLocalizedString("ManualSourceAddAccessibility", value: "Add a GitHub source for %@", comment: "Accessibility label of the button that adds a GitHub source. The placeholder is the app name."), self.app.name))
				}
			}
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 11)
		.onAppear { self.reload() }
		.onReceive(NotificationCenter.default.publisher(for: .manualSourcesDidChange)) { _ in self.reload() }
		.sheet(isPresented: self.$showsSheet) {
			ManualSourceSheet(bundleIdentifier: self.app.bundleIdentifier)
		}
	}

	private func reload() {
		self.repository = ManualSources.repository(for: self.app.bundleIdentifier)
	}
}

/// Asks for the GitHub repository to attach to an app.
private struct ManualSourceSheet: View {
	let bundleIdentifier: String
	@Environment(\.dismiss) private var dismiss
	@State private var input = ""
	@State private var hasEdited = false

	private var result: Result<GitHubRepository, GitHubRepository.ParseError> {
		GitHubRepository.parse(self.input)
	}

	private var errorMessage: String? {
		guard self.hasEdited, case .failure(let error) = self.result else { return nil }
		return error.errorDescription
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text(NSLocalizedString("ManualSourceSheetTitle", value: "Add GitHub Source", comment: "Title of the sheet for attaching a GitHub repository to an app."))
				.font(.title3.weight(.semibold))
				.accessibilityAddTraits(.isHeader)
			Text(NSLocalizedString("ManualSourceSheetText", value: "Enter a GitHub repository as owner/repo or paste its address. Tidemark compares the latest stable release with the installed version. Drafts and pre-releases are ignored.", comment: "Explanation in the sheet for attaching a GitHub repository to an app."))
				.font(.callout)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			TextField(NSLocalizedString("ManualSourcePlaceholder", value: "owner/repo", comment: "Placeholder of the repository field in the Add GitHub Source sheet."), text: self.$input)
				.textFieldStyle(.roundedBorder)
				.accessibilityLabel(NSLocalizedString("ManualSourceFieldAccessibility", value: "GitHub repository", comment: "Accessibility label of the repository field in the Add GitHub Source sheet."))
				.onChange(of: self.input) { _, _ in self.hasEdited = true }
				.onSubmit { self.add() }
			if let message = self.errorMessage {
				Text(message)
					.font(.caption)
					.foregroundStyle(Color(nsColor: Theme.Color.warningText))
					.fixedSize(horizontal: false, vertical: true)
			}
			HStack {
				Spacer()
				Button(NSLocalizedString("CancelAction", comment: "Cancel button in an update dialogue"), role: .cancel) { self.dismiss() }
					.keyboardShortcut(.cancelAction)
				Button(NSLocalizedString("ManualSourceAddButton", value: "Add", comment: "Button that attaches the entered GitHub repository.")) { self.add() }
					.keyboardShortcut(.defaultAction)
					.disabled({ if case .failure = self.result { true } else { false } }())
			}
		}
		.padding(20)
		.frame(width: 400)
	}

	private func add() {
		self.hasEdited = true
		guard case .success(let repository) = self.result else { return }
		ManualSources.set(repository, for: self.bundleIdentifier)
		self.dismiss()
	}
}
