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
	@State private var showsSourceSheet = false
	@State private var manualSourcesRevision = 0
	/// The update the user wants to undo.
	@State private var undoing: UpdateLogEntry?
	/// Whether the technical details are open. The choice holds for every app.
	@AppStorage("DetailShowsDetailsKey") private var showsDetails = false

	var body: some View {
		Group {
			if let app = self.model.app {
				self.page(app)
			} else if let multiple = self.model.multipleSelection {
				self.multipleSelection(multiple)
			} else {
				OverviewView(overview: self.model.overview, log: self.model.history) { self.model.list?.reveal($0) }
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Color(nsColor: Theme.Color.windowBackground))
		.tint(Color(nsColor: Theme.Color.accent))
	}

	/// What the user came for is at the top: the versions and what is new. Everything technical follows below.
	private func page(_ app: App) -> some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				self.versionCard(app)
				self.catalogCard(app)
				self.sourceSuggestion(app)
				self.releaseNotes
				self.notes(for: app)
				if AutoInstaller.isEligibleSource(app) {
					AutoInstallToggle(bundleIdentifier: app.bundleIdentifier)
						.id(app.bundleIdentifier)
				}
				if app.source == .appStore {
					AppStoreAutoUpdateCard()
				}
				self.adoptionCard(app)
				self.details(app)
			}
			.padding(.horizontal, 24)
			.padding(.top, 10)
			.padding(.bottom, 24)
			.frame(maxWidth: 760, alignment: .leading)
			.frame(maxWidth: .infinity)
		}
		// The app and its button stay in place while the notes scroll below them.
		.safeAreaBar(edge: .top, spacing: 0) { self.header(app) }
		.id(app.identifier)
		.modifier(HomebrewAdoptAlerts(model: self.model.adoption, appName: app.name))
		.modifier(UndoUpdateAlerts(model: self.model.history, entry: self.$undoing))
		.sheet(isPresented: self.$showsSourceSheet) { ManualSourceSheet(bundleIdentifier: app.bundleIdentifier) }
		.onReceive(NotificationCenter.default.publisher(for: .manualSourcesDidChange)) { _ in self.manualSourcesRevision += 1 }
	}

	/// The GitHub repository the user attached to the app.
	private func manualSource(of app: App) -> GitHubRepository? {
		_ = self.manualSourcesRevision
		return ManualSources.repository(for: app.bundleIdentifier)
	}

	private func canAddSource(to app: App) -> Bool {
		return ManualSources.canAddSource(for: app.bundle.source) && self.manualSource(of: app) == nil
	}

	// MARK: - Homebrew

	/// The card telling what the Homebrew catalog has, for an app that is probably outdated.
	@ViewBuilder private func catalogCard(_ app: App) -> some View {
		if let version = app.catalogVersion, let hint = app.catalogHint {
			HStack(alignment: .center, spacing: 12) {
				Text(String(format: NSLocalizedString("CatalogCardText", value: "The Homebrew catalog lists version %1$@, you have %2$@. Tidemark cannot check this app itself: open it and look for its own update, or get the new version from its website.", comment: "Text of the card for an app that is probably outdated. The first placeholder is the version in the catalog, the second the installed version."), version, app.version.versionNumber ?? app.version.buildNumber ?? ""))
					.font(.system(size: 12))
					.foregroundStyle(.secondaryText)
					.fixedSize(horizontal: false, vertical: true)
				Spacer(minLength: 8)
				if let homepage = hint.homepage {
					Button(NSLocalizedString("CatalogOpenWebsite", value: "Open Website", comment: "Button that opens the website of an app that is probably outdated.")) { NSWorkspace.shared.open(homepage) }
						.buttonStyle(.quiet)
						.help(homepage.host() ?? homepage.absoluteString)
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 11)
			.frame(maxWidth: .infinity, alignment: .leading)
			.card()
		}
	}

	/// The card of the hand over to Homebrew. Apps Tidemark can check have the offer in the menu only.
	@ViewBuilder private func adoptionCard(_ app: App) -> some View {
		if let adoption = self.model.adoption {
			HomebrewAdoptCard(model: adoption, showsOffer: app.catalogHint != nil)
		}
	}

	/// Offers to attach a repository to an app nothing knows.
	@ViewBuilder private func sourceSuggestion(_ app: App) -> some View {
		if app.isUnchecked, self.canAddSource(to: app) {
			HStack(alignment: .center, spacing: 12) {
				Text(NSLocalizedString("ManualSourceHelp", value: "Link a GitHub repository to check its releases for this app.", comment: "Help text next to the button that adds a GitHub source."))
					.font(.system(size: 12))
					.foregroundStyle(.secondaryText)
					.fixedSize(horizontal: false, vertical: true)
				Spacer(minLength: 8)
				self.addSourceButton(app).buttonStyle(.quiet)
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 11)
			.frame(maxWidth: .infinity, alignment: .leading)
			.card()
		}
	}

	private func addSourceButton(_ app: App) -> some View {
		Button(NSLocalizedString("ManualSourceAddAction", value: "Add Source…", comment: "Button that opens the sheet for attaching a GitHub repository to an app.")) { self.showsSourceSheet = true }
			.accessibilityLabel(String(format: NSLocalizedString("ManualSourceAddAccessibility", value: "Add a GitHub source for %@", comment: "Accessibility label of the button that adds a GitHub source. The placeholder is the app name."), app.name))
	}

	// MARK: - Multiple selection

	private func multipleSelection(_ multiple: DetailModel.MultipleSelection) -> some View {
		VStack(spacing: 14) {
			Image(systemName: "square.stack.3d.up")
				.font(.system(size: 44))
				.foregroundStyle(.secondaryText)
				.accessibilityHidden(true)
			Text(String(format: NSLocalizedString("MultipleAppsSelected", value: "%d apps selected", comment: "Title of the detail column when several apps are selected. The placeholder is the number of apps."), multiple.count))
				.font(.title2.weight(.semibold))
			if multiple.updatableCount > 0 {
				Button(String(format: NSLocalizedString("UpdateSelectedCount", value: "Update Selected (%d)", comment: "Button that updates only the selected apps. The placeholder is the number of apps that can be updated."), multiple.updatableCount)) { self.model.onUpdateSelected?() }
					.buttonStyle(.main)
				.help(NSLocalizedString("UpdateSelectedToolTip", value: "Update only the selected apps", comment: "Tool tip of the button that updates only the selected apps."))
			}
			if multiple.updatableCount == 0 {
				Text(NSLocalizedString("SelectedNoneUpdatableNote", value: "Tidemark can't install an update for any of these.", comment: "Note under the selection summary when none of the selected apps has an update Tidemark can install."))
					.font(.callout)
					.foregroundStyle(.secondaryText)
					.multilineTextAlignment(.center)
			} else if multiple.count > multiple.updatableCount {
				Text(String(format: NSLocalizedString("SelectedNotUpdatableNote", value: "%d of them have no update Tidemark can install.", comment: "Note under the selection summary. The placeholder is the number of selected apps without an update Tidemark can install."), multiple.count - multiple.updatableCount))
					.font(.callout)
					.foregroundStyle(.secondaryText)
					.multilineTextAlignment(.center)
			}
		}
		.padding(24)
	}

	// MARK: - Header

	private func header(_ app: App) -> some View {
		HStack(alignment: .center, spacing: 16) {
			AppIconView(app: app, size: 60)
			VStack(alignment: .leading, spacing: 3) {
				Text(app.name)
					.font(.system(size: 24, weight: .bold))
					.lineLimit(1)
					.minimumScaleFactor(0.75)
					.truncationMode(.middle)
					.textSelection(.enabled)
					.help(app.name)
					.accessibilityAddTraits(.isHeader)
				UpdateStatusLine(app: app) {
					// The line keeps its place while the developer is read from the signature.
					Text(self.subtitle(app) ?? "\u{00A0}").lineLimit(1).truncationMode(.tail).help(self.subtitle(app) ?? "")
				}
				.id(app.identifier)
				.font(.system(size: 12.5))
				.foregroundStyle(.secondaryText)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			ActionButton(app: app, prominent: true)
				.id(app.identifier)
			self.commandsMenu(app)
		}
		.padding(.horizontal, 24)
		.padding(.bottom, 14)
		.frame(maxWidth: 760)
		.frame(maxWidth: .infinity)
	}

	/// Who updates the app if Tidemark does not, or else who made it.
	private func subtitle(_ app: App) -> String? {
		if let note = app.externalUpdateNote { return note }
		// Anybody can write any name into a signature. Only a name Apple confirms belongs next to the app's name.
		guard let signature = self.model.signature, signature.status == .valid, signature.isTeamVerified || signature.kind == .apple || signature.kind == .appStore else { return nil }
		return signature.developerName
	}

	/// Everything that is needed now and then.
	@ViewBuilder private func commandsMenu(_ app: App) -> some View {
		if let list = self.model.list {
			let title = NSLocalizedString("MoreActionsMenu", value: "More Actions", comment: "Tool tip and accessibility label of the menu with further commands for the shown app.")
			Menu {
				appCommands(for: app, model: list)
				if self.canAddSource(to: app) || self.model.adoption?.token != nil {
					Divider()
				}
				if self.canAddSource(to: app) {
					Button(NSLocalizedString("ManualSourceMenuAction", value: "Add GitHub Source…", comment: "Menu command that opens the sheet for attaching a GitHub repository to an app.")) { self.showsSourceSheet = true }
				}
				if let adoption = self.model.adoption, adoption.token != nil {
					Button(NSLocalizedString("HomebrewAdoptAction", value: "Hand Over to Homebrew…", comment: "Button that hands an app over to Homebrew.")) { adoption.requestHandOver() }
						.disabled(adoption.isRunning || adoption.isBusy)
				}
			} label: {
				Image(systemName: "ellipsis")
					.font(.system(size: 14, weight: .semibold))
					.frame(width: 20, height: 20)
			}
			.menuStyle(.button)
			.buttonStyle(.glass)
			.buttonBorderShape(.circle)
			.menuIndicator(.hidden)
			.fixedSize()
			.help(title)
			.accessibilityLabel(title)
		}
	}

	// MARK: - Version

	private static let dateFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.timeStyle = .none
		formatter.dateStyle = .medium
		formatter.doesRelativeDateFormatting = true
		return formatter
	}()

	/// The installed version and, if there is one, the version that replaces it.
	private func versionCard(_ app: App) -> some View {
		let information = app.localizedVersionInformation
		let installed = NSLocalizedString("InstalledVersionLabel", value: "Installed", comment: "Label above the installed version in the version card.")
		return VStack(alignment: .leading, spacing: 0) {
			HStack(spacing: 16) {
				if app.updateAvailable, let information, let new = information.rawNew, new != information.rawCurrent {
					self.labeled(installed) { Text(information.rawCurrent).foregroundStyle(.secondaryText) }
					Image(systemName: "arrow.right")
						.font(.system(size: 14, weight: .semibold))
						.foregroundStyle(.secondaryText)
						.accessibilityHidden(true)
					self.labeled(NSLocalizedString("NewVersionLabel", value: "New", comment: "Label above the available version in the version card.")) {
						Text(new).foregroundStyle(Color(nsColor: Theme.Color.accentText))
					}
					Spacer(minLength: 0)
					self.releaseDate(app)
				} else {
					self.labeled(installed) { Text(information?.rawCurrent ?? "—") }
					Spacer(minLength: 0)
					self.status(app)
				}
			}
			.padding(16)
			if let failure = self.failure(app) {
				Divider().padding(.horizontal, 16)
				VStack(alignment: .leading, spacing: 2) {
					if let title = failure.title { Text(title).fontWeight(.medium) }
					Text(failure.reason).foregroundStyle(.secondaryText)
				}
				.font(.system(size: 12))
				.textSelection(.enabled)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 16)
				.padding(.vertical, 11)
			}
			if let putAside = PutAside(app), let list = self.model.list {
				Divider().padding(.horizontal, 16)
				HStack(spacing: 12) {
					Text(putAside.text).foregroundStyle(.secondaryText)
					Spacer(minLength: 8)
					Button(putAside.undoTitle) { putAside.undo(for: app, model: list) }
						.buttonStyle(.quiet)
				}
				.font(.system(size: 12))
				.padding(.horizontal, 16)
				.padding(.vertical, 9)
			}
			if let entry = self.model.undoableUpdate {
				Divider().padding(.horizontal, 16)
				HStack(spacing: 12) {
					Text(String(format: NSLocalizedString("UpdatedFromNote", value: "Updated from %1$@ · %2$@", comment: "Line in the version card next to the Undo button. The first placeholder is the version before the update, the second when it was installed, e.g. 'yesterday'."), entry.fromVersion, entry.date.formatted(.relative(presentation: .named))))
						.monospacedDigit()
						.foregroundStyle(.secondaryText)
					Spacer(minLength: 8)
					UndoUpdateButton(model: self.model.history, entry: entry) { self.undoing = entry }
				}
				.font(.system(size: 12))
				.padding(.horizontal, 16)
				.padding(.vertical, 9)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
	}

	private func labeled(_ label: String, alignment: HorizontalAlignment = .leading, @ViewBuilder value: () -> some View) -> some View {
		VStack(alignment: alignment, spacing: 2) {
			Text(label)
				.font(.system(size: 11.5))
				.foregroundStyle(.secondaryText)
			value()
				.font(.system(size: 17, weight: .semibold))
				.monospacedDigit()
				.lineLimit(1)
				.minimumScaleFactor(0.65)
				.textSelection(.enabled)
		}
		.accessibilityElement(children: .combine)
	}

	/// When the new version was released, or when Tidemark first saw it.
	@ViewBuilder private func releaseDate(_ app: App) -> some View {
		if let date = app.displayDate {
			let label = app.latestUpdateDate != nil
				? NSLocalizedString("ReleasedLabel", value: "Released", comment: "Label above the release date in the version card.")
				: NSLocalizedString("FirstSeenLabel", value: "First seen", comment: "Label above the date Tidemark first saw the new version, shown in the version card when the release date is not known.")
			VStack(alignment: .trailing, spacing: 2) {
				Text(label).font(.system(size: 11.5)).foregroundStyle(.secondaryText)
				Text(Self.dateFormatter.string(from: date)).font(.system(size: 13)).lineLimit(1)
			}
			.fixedSize()
			.accessibilityElement(children: .combine)
			.help(app.latestUpdateDate == nil ? NSLocalizedString("FirstSeenDateTooltip", value: "Tidemark first saw this version on this date", comment: "Tooltip of the date column, shown when the update source does not provide a release date and the date therefore marks when the update was first seen.") : "")
		}
	}

	/// What the last check said about an app without an update.
	private func status(_ app: App) -> some View {
		HStack(spacing: 6) {
			if app.checkFailed || app.isProbablyOutdated {
				Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warningText).accessibilityHidden(true)
			} else if app.remoteVersion != nil {
				Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Theme.Color.accentText)).accessibilityHidden(true)
			}
			Text(VersionStatus.note(for: app))
				.foregroundStyle(.secondaryText)
				.multilineTextAlignment(.trailing)
				.fixedSize(horizontal: false, vertical: true)
		}
		.help(app.error?.localizedDescription ?? "")
	}

	/// Why the app could not be checked.
	private func failure(_ app: App) -> (title: String?, reason: String)? {
		if let error = app.error as? LatestError, error.isGitHubError, let reason = error.failureReason {
			return (error.localizedDescription, reason)
		}
		guard app.checkFailed, let error = app.error else { return nil }
		return (nil, (error as? LatestError)?.failureReason ?? error.localizedDescription)
	}

	// MARK: - Details

	/// The technical facts, closed behind one line that says whether anything is wrong with the app.
	private func details(_ app: App) -> some View {
		let trust = TrustSummary(self.model.signature, isLoading: self.model.isLoadingSignature)
		return VStack(spacing: 0) {
			Button { withAnimation(.snappy(duration: 0.2)) { self.showsDetails.toggle() } } label: {
				HStack(spacing: 9) {
					TrustSymbol(trust: trust)
					Text(trust?.text ?? NSLocalizedString("TechnicalDetailsTitle", value: "Technical details", comment: "Title of the technical details of an app when nothing is known about its signature."))
						.fontWeight(.medium)
					Spacer(minLength: 8)
					Text(self.showsDetails ? NSLocalizedString("HideDetailsAction", value: "Hide Details", comment: "Closes the technical details of an app.") : NSLocalizedString("ShowDetailsAction", value: "Details", comment: "Opens the technical details of an app."))
						.foregroundStyle(.secondaryText)
					Image(systemName: "chevron.right")
						.font(.system(size: 11, weight: .semibold))
						.foregroundStyle(.secondaryText)
						.rotationEffect(.degrees(self.showsDetails ? 90 : 0))
						.accessibilityHidden(true)
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 13)
				.contentShape(.rect)
			}
			.buttonStyle(.plain)
			if self.showsDetails {
				self.detailRows(app)
			}
		}
		.card()
	}

	@ViewBuilder private func detailRows(_ app: App) -> some View {
		let settings = AppListSettings.shared
		if let repository = self.manualSource(of: app) {
			Divider().padding(.leading, 16)
			ManualSourceRow(bundleIdentifier: app.bundleIdentifier, repository: repository)
		} else if app.source != .vendor, let name = app.source.badgeName {
			Divider().padding(.leading, 16)
			self.informationRow(NSLocalizedString("ManualSourceLabel", value: "Source", comment: "Label of the row showing the GitHub repository attached to an app.")) { Text(name) }
		}
		self.signatureRows
		if app.architecture != .unknown {
			Divider().padding(.leading, 16)
			self.informationRow(NSLocalizedString("DetailArchitectureLabel", value: "Architecture", comment: "Label of the row showing which processors the app supports.")) {
				self.architectureValue(app.architecture)
			}
		}
		if !app.updateAvailable, let date = app.latestUpdateDate {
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
		if settings.includeUnsupportedApps || settings.includeAppsWithLimitedSupport {
			Divider().padding(.leading, 16)
			self.informationRow(NSLocalizedString("DetailSupportLabel", value: "Support", comment: "Label of the support status row.")) {
				Button { self.showsSupportInfo = true } label: {
					HStack(spacing: 5) {
						Text(app.source.supportState.compactLabel)
						Image(systemName: "info.circle").accessibilityHidden(true)
					}
					.foregroundStyle(.secondaryText)
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.accessibilityHint(NSLocalizedString("DetailSupportHint", value: "Shows what Tidemark can do for this app", comment: "Accessibility hint of the support status button in the details. It opens an explanation."))
				.popover(isPresented: self.$showsSupportInfo, arrowEdge: .bottom) {
					SupportInfoView(state: app.source.supportState)
				}
			}
		}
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
				Text(name).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
				if let team = signature.teamIdentifier {
					Text("(\(team))").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondaryText).textSelection(.enabled).fixedSize()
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
				Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warningText).accessibilityHidden(true)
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
				Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warningText).accessibilityHidden(true)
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
				.foregroundStyle(.warningText)
				.accessibilityHidden(true)
			Text(text)
				.font(.system(size: 12))
				.foregroundStyle(.secondaryText)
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
				.foregroundStyle(.secondaryText)
				.multilineTextAlignment(.trailing)
				.layoutPriority(1)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 11)
	}

	// MARK: - Release Notes

	private var notesTitle: some View {
		Text(NSLocalizedString("WhatsNewTitle", value: "What’s New", comment: "Title above the release notes."))
			.font(.system(size: 17, weight: .bold))
			.padding(.horizontal, 4)
			.accessibilityAddTraits(.isHeader)
	}

	@ViewBuilder private var releaseNotes: some View {
		switch self.model.notes {
		case .none:
			EmptyView()
		case .loading:
			VStack(alignment: .leading, spacing: 10) {
				self.notesTitle
				ProgressView()
					.controlSize(.small)
					.accessibilityLabel(Bundle.main.localizedString(forKey: "iLi-Yb-UfX.title", value: "Loading Release Notes", table: "Main"))
					.frame(maxWidth: .infinity, minHeight: 120)
					.card()
			}
			.padding(.top, 8)
		case .notes(let text, let isGeneric):
			VStack(alignment: .leading, spacing: 10) {
				HStack {
					self.notesTitle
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
				ReleaseNotesCard(text: text)
			}
			.padding(.top, 8)
		case .failed(let error, let url):
			let localized = error as? LocalizedError
			HStack(alignment: .center, spacing: 12) {
				VStack(alignment: .leading, spacing: 2) {
					Text(localized?.failureReason != nil ? error.localizedDescription : Bundle.main.localizedString(forKey: "Cm3-IX-Kw4.title", value: "Failed to load the release notes!", table: "Main"))
						.fontWeight(.medium)
					Text(localized?.failureReason ?? error.localizedDescription)
						.font(.system(size: 12))
						.foregroundStyle(.secondaryText)
				}
				.fixedSize(horizontal: false, vertical: true)
				Spacer(minLength: 8)
				if let url {
					Button(NSLocalizedString("RetryScanAction", value: "Try Again", comment: "Button that retries a failed or partial update check.")) { self.model.retry() }
						.buttonStyle(.quiet)
					Button(NSLocalizedString("OpenInBrowserAction", value: "Open in Browser", comment: "Button that opens the release notes page in the default browser.")) { NSWorkspace.shared.open(url) }
						.buttonStyle(.quiet)
				}
			}
			.padding(16)
			.frame(maxWidth: .infinity, alignment: .leading)
			.card()
		}
	}
}

extension View {
	/// The grouped card surface.
	func card() -> some View {
		self.background(Color(nsColor: Theme.Color.card), in: .rect(cornerRadius: Theme.Radius.card))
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
	let model: HomebrewAdoptModel
	/// Whether to offer the hand over. Otherwise only a hand over started from the menu is shown.
	let showsOffer: Bool

	var body: some View {
		Group {
			if self.model.token != nil, self.showsOffer || self.model.isRunning {
				HStack(alignment: .center, spacing: 12) {
					if self.model.isRunning {
						ProgressView().controlSize(.small)
						Text(NSLocalizedString("HomebrewAdoptRunning", value: "Handing over to Homebrew…", comment: "Shown while an app is being handed over to Homebrew."))
							.font(.system(size: 12))
							.foregroundStyle(.secondaryText)
						Spacer(minLength: 0)
					} else {
						Text(NSLocalizedString("HomebrewAdoptCardText", value: "Homebrew knows this app. If you hand it over, Tidemark can install its updates from then on.", comment: "Text of the card offering to hand an app over to Homebrew."))
							.font(.system(size: 12))
							.foregroundStyle(.secondaryText)
							.fixedSize(horizontal: false, vertical: true)
						Spacer(minLength: 8)
					}
					if self.showsOffer {
						Button(NSLocalizedString("HomebrewAdoptAction", value: "Hand Over to Homebrew…", comment: "Button that hands an app over to Homebrew.")) { self.model.requestHandOver() }
							.buttonStyle(.quiet)
							.disabled(self.model.isRunning || self.model.isBusy)
					}
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 11)
				.frame(maxWidth: .infinity, alignment: .leading)
				.card()
			} else if let name = self.model.handedOverAppName {
				Text(String(format: NSLocalizedString("HomebrewAdoptDone", value: "Homebrew now manages %@.", comment: "Shown after an app was handed over to Homebrew. The placeholder is the app name."), name))
					.font(.system(size: 12))
					.foregroundStyle(.secondaryText)
					.padding(.horizontal, 4)
			}
		}
	}
}

/// The questions and failures of a hand over to Homebrew. They belong to the page, because the card is not always there.
private struct HomebrewAdoptAlerts: ViewModifier {
	let model: HomebrewAdoptModel?
	let appName: String

	func body(content: Content) -> some View {
		if let model = self.model {
			content
				.alert(String(format: NSLocalizedString("HomebrewAdoptConfirmTitle", value: "Hand over %@ to Homebrew?", comment: "Title of the alert asking whether to hand an app over to Homebrew. The placeholder is the app name."), self.appName), isPresented: Binding(get: { model.showsConfirmation }, set: { model.showsConfirmation = $0 })) {
					Button(NSLocalizedString("HomebrewAdoptConfirmButton", value: "Hand Over", comment: "Confirm button of the alert asking whether to hand an app over to Homebrew.")) { model.confirm() }
					Button(NSLocalizedString("CancelAction", comment: "Cancel button in an update dialogue"), role: .cancel) {}
				} message: {
					Text(String(format: NSLocalizedString("HomebrewAdoptConfirmMessage", value: "Homebrew will manage %1$@ from now on. It keeps the installed app and never replaces it. If the installed version differs from the cask, Homebrew may refuse and nothing changes.\n\nCommand: brew install --cask --adopt %2$@", comment: "Message of the alert asking whether to hand an app over to Homebrew. %1$@ is the app name, %2$@ the cask token."), self.appName, model.token ?? ""))
				}
				.alert(self.failureTitle, isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
					Button(NSLocalizedString("OKAction", value: "OK", comment: "Button that dismisses an alert."), role: .cancel) {}
				} message: {
					Text((model.failure as? LocalizedError)?.failureReason ?? "")
				}
		} else {
			content
		}
	}

	private var failureTitle: String {
		self.model?.failure?.localizedDescription ?? NSLocalizedString("HomebrewAdoptFailedError", value: "Homebrew could not take over this app", comment: "Error title when handing an app over to Homebrew failed.")
	}
}

/// The switch that lets Tidemark install the updates of one app by itself.
private struct AutoInstallToggle: View {
	let bundleIdentifier: String
	@State private var isOn = false
	@State private var checksAutomatically = true
	@State private var mode = AutoInstallSettings.Mode.off

	var body: some View {
		HStack(alignment: .center, spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				Text(Self.title).fontWeight(.medium)
				Text(self.note)
					.font(.system(size: 12))
					.foregroundStyle(.secondaryText)
					.fixedSize(horizontal: false, vertical: true)
				if !self.checksAutomatically && self.mode != .off {
					Text(NSLocalizedString("AutoInstallNeedsChecks", value: "Turn on automatic update checks in Settings for this to work.", comment: "Added below the automatic install toggle when automatic update checks are off."))
						.font(.system(size: 12))
						.foregroundStyle(.warningText)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			Spacer(minLength: 8)
			if self.mode == .off {
				// A switch that cannot be used would only be in the way.
				Button(NSLocalizedString("AutoInstallOpenSettings", value: "Open Settings…", comment: "Button that opens the settings for automatic installs.")) { SettingsWindowManager.shared.show(.automation) }
					.buttonStyle(.quiet)
			} else {
				Toggle(Self.title, isOn: Binding(
					get: { self.isOn },
					set: { value in
						self.isOn = value
						AutoInstallSettings.setEnabled(value, for: self.bundleIdentifier)
					}
				))
				.labelsHidden()
				.toggleStyle(.switch)
			}
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.card()
		.onAppear { self.reload() }
		.onReceive(NotificationCenter.default.publisher(for: .autoInstallSettingsDidChange)) { _ in self.reload() }
		.onReceive(NotificationCenter.default.publisher(for: .automationSettingsDidChange)) { _ in self.reload() }
	}

	private static var title: String { NSLocalizedString("AutoInstallToggle", value: "Install updates automatically", comment: "Toggle in the detail view that lets Tidemark install updates of this app by itself.") }

	private var note: String {
		switch self.mode {
		case .off: NSLocalizedString("AutoInstallModeOffNote", value: "Automatic installs are off for all apps.", comment: "Note in the automatic install card when automatic installs are off for all apps.")
		case .all: NSLocalizedString("AutoInstallModeAllNote", value: "All eligible apps are updated automatically. Turn this off to leave this app out.", comment: "Note below the automatic install toggle when every eligible app is updated automatically.")
		case .chosen: NSLocalizedString("AutoInstallNote", value: "While the app is closed, after a backup, and only if the developer's signature matches.", comment: "Explanation below the automatic install toggle.")
		}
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
		HStack(alignment: .center, spacing: 12) {
			VStack(alignment: .leading, spacing: 2) {
				HStack(alignment: .firstTextBaseline, spacing: 6) {
					Text(AppStoreAutoUpdate.title).fontWeight(.medium)
					Text(AppStoreAutoUpdate.valueText(for: self.state))
						.foregroundStyle(self.state == .on ? .secondaryText : .warningText)
				}
				Text(AppStoreAutoUpdate.noteText(for: self.state, isManaged: self.isManaged))
					.font(.system(size: 12))
					.foregroundStyle(.secondaryText)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 8)
			if AppStoreAutoUpdate.offersToOpenAppStore(for: self.state, isManaged: self.isManaged) {
				Button(AppStoreAutoUpdate.openAppStoreTitle) { AppStoreAutoUpdate.openAppStore() }
					.buttonStyle(.quiet)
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

/// The row that shows and removes the GitHub repository attached to an app.
private struct ManualSourceRow: View {
	let bundleIdentifier: String
	let repository: GitHubRepository

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: 12) {
			Text(NSLocalizedString("ManualSourceLabel", value: "Source", comment: "Label of the row showing the GitHub repository attached to an app."))
			Spacer(minLength: 8)
			Link("\(App.Source.github.badgeName ?? "GitHub") · \(self.repository.slug)", destination: self.repository.pageURL)
				.textSelection(.enabled)
				.help(self.repository.pageURL.absoluteString)
			Button(NSLocalizedString("ManualSourceRemoveAction", value: "Remove Source", comment: "Button that removes the GitHub repository attached to an app.")) {
				ManualSources.set(nil, for: self.bundleIdentifier)
			}
			.buttonStyle(.quiet)
			.accessibilityLabel(String(format: NSLocalizedString("ManualSourceRemoveAccessibility", value: "Remove GitHub source %@", comment: "Accessibility label of the button that removes the GitHub source. The placeholder is the repository as owner/repo."), self.repository.slug))
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 11)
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
				.foregroundStyle(.secondaryText)
				.fixedSize(horizontal: false, vertical: true)
			TextField(NSLocalizedString("ManualSourcePlaceholder", value: "owner/repo", comment: "Placeholder of the repository field in the Add GitHub Source sheet."), text: self.$input)
				.textFieldStyle(.roundedBorder)
				.accessibilityLabel(NSLocalizedString("ManualSourceFieldAccessibility", value: "GitHub repository", comment: "Accessibility label of the repository field in the Add GitHub Source sheet."))
				.onChange(of: self.input) { _, _ in self.hasEdited = true }
				.onSubmit { self.add() }
			if let message = self.errorMessage {
				Text(message)
					.font(.caption)
					.foregroundStyle(.warningText)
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
