//
//  EmptyStateView.swift
//  Latest
//

import AppKit

/// The states the empty screen can show.
enum EmptyState {

	/// All apps are up to date.
	case upToDate(lastCheck: Date?)

	/// A search did not return any results.
	case noSearchResults

	/// The installed apps are currently being checked.
	case checking

	/// Updates exist, but the current settings hide them.
	case hiddenUpdates(count: Int)

	/// Some apps could not be checked.
	case scanPartial(failedApps: Int)

	/// No app could be checked successfully.
	case scanFailed(failedApps: Int)

	/// No scan has completed yet. This is not evidence that apps are current.
	case neverChecked

	/// The last scan found no apps it could check.
	case nothingToCheck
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

		case .noSearchResults:
			self.imageView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("NoSearchResultsTitle", value: "No matching apps", comment: "Empty state title when an app search has no results.")
			self.subtitleLabel.stringValue = NSLocalizedString("NoSearchResultsDescription", value: "Try a different name or search term.", comment: "Empty state description when an app search has no results.")
			self.actionButton.isHidden = true

		case .checking:
			self.imageView.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("CheckingForUpdatesStatus", value: "Checking for updates…", comment: "Status shown while installed apps are checked for updates.")
			self.subtitleLabel.stringValue = NSLocalizedString("CheckingForUpdatesDescription", value: "Installed apps are being checked. This may take a moment.", comment: "Description shown during the first update check.")
			self.actionButton.isHidden = true

		case .hiddenUpdates(let count):
			self.imageView.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
			self.imageView.contentTintColor = .secondaryLabelColor
			self.titleLabel.stringValue = NSLocalizedString("HiddenUpdatesTitle", value: "Updates are hidden", comment: "Empty state title when updates exist but are filtered out by the current settings.")
			if count == 1 {
				self.subtitleLabel.stringValue = NSLocalizedString("HiddenUpdatesDescriptionOne", value: "One app has an update, but limited-support apps are hidden.", comment: "Empty state description when one update is hidden by the limited-support setting.")
			} else {
				let format = NSLocalizedString("HiddenUpdatesDescriptionMany", value: "%d apps have updates, but limited-support apps are hidden.", comment: "Empty state description when multiple updates are hidden by the limited-support setting. The placeholder is the number of apps.")
				self.subtitleLabel.stringValue = String.localizedStringWithFormat(format, count)
			}
			self.actionButton.title = NSLocalizedString("ShowLimitedSupportAction", value: "Show Limited Support", comment: "Button on the empty updates screen that reveals apps with limited support.")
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
			self.subtitleLabel.stringValue = NSLocalizedString("NothingToCheckDescription", value: "Latest found no apps it can check in the watched folders.", comment: "Empty state description when the last update check had no apps to check.")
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