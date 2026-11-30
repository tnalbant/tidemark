//
//  EmptyStateView.swift
//  Latest
//

import AppKit

/// The states the empty screen can show.
enum EmptyState: Equatable {

	/// All apps are up to date.
	case upToDate(lastCheck: Date?)

	/// A search did not return any results. The associated value is the search text.
	case noSearchResults(query: String)

	/// The selected list filter has no apps, although other filters do.
	case emptyFilter

	/// The installed apps are currently being checked.
	case checking

	/// Updates exist, but the current settings hide them.
	case hiddenUpdates(count: Int, reason: HiddenUpdatesReason)

	/// Some apps could not be checked.
	case scanPartial(failedApps: Int)

	/// No app could be checked successfully.
	case scanFailed(failedApps: Int)

	/// No scan has completed yet. This is not evidence that apps are current.
	case neverChecked

	/// The last scan found no apps it could check.
	case nothingToCheck
}

/// Which list settings hide the updates that exist.
struct HiddenUpdatesReason: Equatable {

	/// At least one hidden update comes from an app with limited support.
	var limitedSupport: Bool

	/// At least one hidden update comes from an unsupported app.
	var unsupported: Bool

	/// Whether limited support is the only reason, which has a dedicated explanation.
	var isLimitedSupportOnly: Bool {
		self.limitedSupport && !self.unsupported
	}
}

extension EmptyState {

	/// Picks the explanation that matches why the list is really empty.
	///
	/// The order matters: what the user typed and the filter they chose explain an empty list
	/// before any global setting or scan state does, and "up to date" is only claimed after a
	/// scan that actually succeeded.
	///
	/// - Parameters:
	///   - query: The current search text, if any.
	///   - filter: The selected list filter.
	///   - hasAppsInOtherFilters: Whether the unfiltered list would show apps.
	///   - isChecking: Whether a scan is running.
	///   - hiddenUpdates: The count and reason for updates hidden by settings, if any.
	///   - lastOutcome: The outcome of the last scan.
	///   - lastCheck: When the last scan finished.
	static func resolve(query: String?, filter: AppListSnapshot.ListFilter, hasAppsInOtherFilters: Bool, isChecking: Bool, hiddenUpdates: (count: Int, reason: HiddenUpdatesReason)?, lastOutcome: UpdateCheckOutcome?, lastCheck: Date?) -> EmptyState {
		if let query, !query.isEmpty {
			return .noSearchResults(query: query)
		}

		if isChecking {
			return .checking
		}

		// An empty "Installed" scope next to a populated list is not a scan problem. The
		// "Updates" scope is explained below, because "no updates" depends on the scan result.
		if filter == .installed, hasAppsInOtherFilters {
			return .emptyFilter
		}

		if let hiddenUpdates, hiddenUpdates.count > 0 {
			return .hiddenUpdates(count: hiddenUpdates.count, reason: hiddenUpdates.reason)
		}

		switch lastOutcome {
		case .failed(let count)?:
			return .scanFailed(failedApps: count)
		case .partial(let count)?:
			return .scanPartial(failedApps: count)
		case .none:
			return .neverChecked
		case .nothingToCheck?:
			return .nothingToCheck
		case .success?:
			return .upToDate(lastCheck: lastCheck)
		}
	}

}

/// The screen shown when a list has no content.
///
/// It combines an icon, a title, an explanation and an optional action so that every empty
/// situation in the app explains itself.
final class EmptyStateView: NSView {

	private let imageView = NSImageView()
	private let titleLabel = NSTextField(labelWithString: "")
	private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
	private let actionButton = NSButton()

	/// The action button, exposed so the window can include it in the keyboard focus loop.
	var actionControl: NSView { self.actionButton }

	/// The action performed when the button is pressed.
	var onAction: (() -> Void)?

	init() {
		super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 200))

		self.translatesAutoresizingMaskIntoConstraints = false

		self.imageView.translatesAutoresizingMaskIntoConstraints = false
		self.imageView.imageScaling = .scaleProportionallyUpOrDown
		self.imageView.setAccessibilityHidden(true)
		self.imageView.contentTintColor = .controlAccentColor
		self.actionButton.contentTintColor = Theme.Color.accent

		self.titleLabel.translatesAutoresizingMaskIntoConstraints = false
		self.titleLabel.font = Theme.Font.section()
		self.titleLabel.textColor = .labelColor
		self.titleLabel.alignment = .center

		self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
		self.subtitleLabel.font = Theme.Font.body()
		self.subtitleLabel.textColor = .secondaryLabelColor
		self.subtitleLabel.alignment = .center
		self.subtitleLabel.preferredMaxLayoutWidth = 260

		self.actionButton.translatesAutoresizingMaskIntoConstraints = false
		self.actionButton.bezelStyle = .rounded
		self.actionButton.target = self
		self.actionButton.action = #selector(performAction)

		let stack = NSStackView(views: [self.imageView, self.titleLabel, self.subtitleLabel, self.actionButton])
		stack.orientation = .vertical
		stack.alignment = .centerX
		stack.spacing = Theme.Spacing.medium
		stack.translatesAutoresizingMaskIntoConstraints = false
		self.addSubview(stack)

		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: self.topAnchor),
			stack.bottomAnchor.constraint(equalTo: self.bottomAnchor),
			stack.leadingAnchor.constraint(equalTo: self.leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: self.trailingAnchor),
			self.imageView.widthAnchor.constraint(equalToConstant: 48),
			self.imageView.heightAnchor.constraint(equalToConstant: 48)
		])
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	/// Shows the given state.
	func configure(with state: EmptyState) {
		switch state {
		case .upToDate(let lastCheck):
			self.imageView.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
			self.imageView.contentTintColor = .controlAccentColor
			self.titleLabel.stringValue = NSLocalizedString("EverythingUpToDateTitle", value: "Everything is up to date", comment: "Empty state title when no updates are available.")
			if let lastCheck {
				self.subtitleLabel.stringValue = ScanStatusFormatter.lastCheckedText(for: lastCheck)
			} else {
				self.subtitleLabel.stringValue = NSLocalizedString("NoUpdatesDescription", value: "Check your installed apps for available updates.", comment: "Description on the empty updates screen before the first check.")
			}
			self.actionButton.title = NSLocalizedString("CheckAgainAction", value: "Check Again", comment: "Button on the empty updates screen that checks for updates again.")
			self.actionButton.isHidden = false

		case .noSearchResults(let query):
			self.imageView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("NoSearchResultsTitle", value: "No matching apps", comment: "Empty state title when an app search has no results.")
			let format = NSLocalizedString("NoSearchResultsQueryDescription", value: "No app matches “%@”. Try a different name or search term.", comment: "Empty state description when an app search has no results. The placeholder is the text that was searched for.")
			self.subtitleLabel.stringValue = String.localizedStringWithFormat(format, query)
			self.actionButton.title = NSLocalizedString("ClearSearchAction", value: "Clear Search", comment: "Button on the empty search screen that clears the search text.")
			self.actionButton.isHidden = false

		case .emptyFilter:
			self.imageView.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("EmptyFilterTitle", value: "No apps in this filter", comment: "Empty state title when the selected list filter has no apps.")
			self.subtitleLabel.stringValue = NSLocalizedString("EmptyFilterDescription", value: "Other filters still list apps. Show all apps to see them.", comment: "Empty state description when the selected list filter has no apps but the full list does.")
			self.actionButton.title = NSLocalizedString("ShowAllAction", value: "Show All", comment: "Button on the empty filter screen that switches back to the full list.")
			self.actionButton.isHidden = false

		case .checking:
			self.imageView.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("CheckingForUpdatesStatus", value: "Checking for updates…", comment: "Status shown while installed apps are checked for updates.")
			self.subtitleLabel.stringValue = NSLocalizedString("CheckingForUpdatesDescription", value: "Installed apps are being checked. This may take a moment.", comment: "Description shown during the first update check.")
			self.actionButton.isHidden = true

		case .hiddenUpdates(let count, let reason):
			self.imageView.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("HiddenUpdatesTitle", value: "Updates are hidden", comment: "Empty state title when updates exist but are filtered out by the current settings.")
			if reason.isLimitedSupportOnly {
				if count == 1 {
					self.subtitleLabel.stringValue = NSLocalizedString("HiddenUpdatesDescriptionOne", value: "One app has an update, but limited-support apps are hidden.", comment: "Empty state description when one update is hidden by the limited-support setting.")
				} else {
					let format = NSLocalizedString("HiddenUpdatesDescriptionMany", value: "%d apps have updates, but limited-support apps are hidden.", comment: "Empty state description when multiple updates are hidden by the limited-support setting. The placeholder is the number of apps.")
					self.subtitleLabel.stringValue = String.localizedStringWithFormat(format, count)
				}
				self.actionButton.title = NSLocalizedString("ShowLimitedSupportAction", value: "Show Limited Support", comment: "Button on the empty updates screen that reveals apps with limited support.")
			} else {
				// Another or a mixed reason, so don't name a single setting that might not help.
				if count == 1 {
					self.subtitleLabel.stringValue = NSLocalizedString("HiddenUpdatesGenericDescriptionOne", value: "One app has an update, but your app list settings hide it.", comment: "Empty state description when one update is hidden by the support settings.")
				} else {
					let format = NSLocalizedString("HiddenUpdatesGenericDescriptionMany", value: "%d apps have updates, but your app list settings hide them.", comment: "Empty state description when multiple updates are hidden by the support settings. The placeholder is the number of apps.")
					self.subtitleLabel.stringValue = String.localizedStringWithFormat(format, count)
				}
				self.actionButton.title = NSLocalizedString("ShowHiddenUpdatesAction", value: "Show Hidden Updates", comment: "Button on the empty updates screen that reveals hidden apps with updates.")
			}
			self.actionButton.isHidden = false

		case .scanPartial(let count):
			self.configureScanIncomplete(failedApps: count, titleKey: "ScanPartialTitle", title: "Some apps could not be checked", descriptionKey: "ScanPartialDescription", description: "%d apps could not be checked. Available update information is shown, but the list may be incomplete.")

		case .scanFailed(let count):
			self.configureScanIncomplete(failedApps: count, titleKey: "ScanFailedTitle", title: "Update check failed", descriptionKey: "ScanFailedDescription", description: "%d apps could not be checked. Latest cannot confirm that everything is up to date.")

		case .neverChecked:
			self.imageView.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("NoUpdateChecksYet", value: "No update check has run yet", comment: "Status before the first update check.")
			self.subtitleLabel.stringValue = NSLocalizedString("NoUpdatesDescription", value: "Check your installed apps for available updates.", comment: "Description on the empty updates screen before the first check.")
			self.actionButton.title = NSLocalizedString("CheckAgainAction", value: "Check Again", comment: "Button on the empty updates screen that checks for updates again.")
			self.actionButton.isHidden = false

		case .nothingToCheck:
			self.imageView.image = NSImage(systemSymbolName: "questionmark.folder", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("NothingToCheckHeadline", value: "No apps to check", comment: "Summary when the last update check had no apps to check.")
			self.subtitleLabel.stringValue = NSLocalizedString("NothingToCheckDescription", value: "Tidemark found no apps it can check in the watched folders.", comment: "Empty state description when the last update check had no apps to check.")
			self.actionButton.title = NSLocalizedString("CheckAgainAction", value: "Check Again", comment: "Button on the empty updates screen that checks for updates again.")
			self.actionButton.isHidden = false
		}
	}

	private func configureScanIncomplete(failedApps: Int, titleKey: String, title: String, descriptionKey: String, description: String) {
		self.imageView.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
		self.imageView.contentTintColor = .systemOrange
		self.titleLabel.stringValue = NSLocalizedString(titleKey, value: title, comment: "Title shown when an update check could not inspect every app.")
		let format = NSLocalizedString(descriptionKey, value: description, comment: "Description shown when an update check could not inspect every app. The placeholder is the number of failed apps.")
		self.subtitleLabel.stringValue = String.localizedStringWithFormat(format, failedApps)
		self.actionButton.title = NSLocalizedString("RetryScanAction", value: "Try Again", comment: "Button that retries a failed or partial update check.")
		self.actionButton.isHidden = false
	}

	@objc private func performAction() {
		self.onAction?()
	}

}