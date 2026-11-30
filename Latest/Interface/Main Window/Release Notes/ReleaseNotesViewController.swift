//
//  UpdateDetailsViewController.swift
//  Latest
//
//  Created by Max Langer on 26.02.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import Cocoa
import WebKit

/// The container for release notes content
fileprivate enum ReleaseNotesContent {
	
	/// The possible values when loading release notes content
	enum ContentType {
		
		/// The release notes view should display a loading indicator.
		case loading
		
		/// The release notes should display an error.
		case error
		
		/// Release notes contents should be displayed.
		case text
	}
    
    /// The loading screen, presenting an activity indicator
    case loading(ReleaseNotesLoadingViewController?)
    
    /// The error screen, explaining what went wrong
    case error(ReleaseNotesErrorViewController?)
    
    /// The actual content
    case text(ReleaseNotesTextViewController?)
    
	/// Exposes the view controller holding the release notes, if available.
    var textController: ReleaseNotesTextViewController? {
        switch self {
        case .text(let controller):
            return controller
        default:
            return nil
        }
    }
    
	/// Exposes the view controller indicating a loading action, if available.
	var loadingController: ReleaseNotesLoadingViewController? {
        switch self {
        case .loading(let controller):
            return controller
        default:
            return nil
        }
	}
	
	/// Exposes the view controller holding an error, if available.
    var errorController: ReleaseNotesErrorViewController? {
        switch self {
        case .error(let controller):
            return controller
        default:
            return nil
        }
    }
    
    /// Returns the current view controller
    var controller: NSViewController? {
        switch self {
        case .loading(let controller):
            return controller
        case .error(let controller):
            return controller
        case .text(let controller):
            return controller
        }
    }
}

/**
 This is a super rudimentary implementation of an release notes viewer.
 It can open urls or display HTML strings right away.
 */
class ReleaseNotesViewController: NSViewController {
    
    @IBOutlet weak var appInfoBackgroundView: NSVisualEffectView!
    @IBOutlet weak var appInfoContentView: NSStackView!
    
    @IBOutlet weak var updateButton: UpdateButton!
	@IBOutlet weak var externalUpdateLabel: NSTextField!
    
    @IBOutlet weak var appNameTextField: NSTextField!
    @IBOutlet weak var appDateTextField: NSTextField!
    @IBOutlet weak var appVersionTextField: NSTextField!
    @IBOutlet weak var appIconImageView: NSImageView!
	
	/// Button indicating the support state of a given app.
	@IBOutlet private weak var supportStateButton: NSButton!
	
	/// The badge showing where the app is updated from.
	private let sourceBadgeView = SourceBadgeView()

	private let appInfoTopSpacing: CGFloat = 12
	private let appInfoContentSpacing: CGFloat = 24

	/// The separate version card and release-notes header.
	private let versionCardView = NSView()
	private let versionEyebrowLabel = NSTextField(labelWithString: "")
	private let versionNoteLabel = NSTextField(labelWithString: "")
	private let notesHeaderView = NSStackView()
	private let notesCardBackgroundView = NSView()
	private let notesTitleLabel = NSTextField(labelWithString: "")
	private let notesBadgeView = NSView()
	private let notesBadgeLabel = NSTextField(labelWithString: "")

	/// The constraint pinning the app info card below the window toolbar.
	///
	/// It is installed once per window; `viewWillAppear` can run multiple times.
	private weak var appInfoTopConstraint: NSLayoutConstraint?

	/// The constraint pinning the card contents below the card's top edge.
	private weak var appInfoContentTopConstraint: NSLayoutConstraint?

	/// Observes appearance changes so the explicit background stays dynamic.
	private var appearanceObservation: NSKeyValueObservation?

	private let releaseNotesProvider = ReleaseNotesProvider()
    
	/// The app currently presented
	private(set) var app: App? {
		didSet {
			// Forward app
			self.updateButton.app = self.app
		}
	}
    
    /// The current content presented on screen
    private var content: ReleaseNotesContent?

	/// Called whenever the focusable views of the detail pane change, so the window can rebuild its Tab loop.
	var onKeyViewLoopChange: (() -> Void)?

	/// The focusable views of the detail pane in Tab order.
	///
	/// Hidden or disabled views are skipped by AppKit, so unavailable ones can stay in the list.
	var keyViewLoopViews: [NSView] {
		var views: [NSView] = [self.updateButton, self.supportStateButton]
		if let textView = self.content?.textController?.textView {
			views.append(textView)
		}
		if let errorController = self.content?.errorController {
			views.append(contentsOf: errorController.actionButtons)
		}
		return views
	}

    // MARK: - View Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()

        // Give the detail pane an explicit dynamic background. Without this, the pane can
        // briefly render white while the window is still resolving its appearance.
        self.view.wantsLayer = true
        self.updateBackgroundColor()
        self.appearanceObservation = self.view.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            self?.updateBackgroundColor()
        }

        self.appNameTextField.font = Theme.Font.display()
        // Long names shrink and end in an ellipsis instead of being clipped; the tooltip has the full name.
        self.appNameTextField.lineBreakMode = .byTruncatingTail
        self.appNameTextField.maximumNumberOfLines = 1
        self.appNameTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.appVersionTextField.font = Theme.Font.version()
        self.appVersionTextField.textColor = .labelColor
        self.appDateTextField.font = Theme.Font.caption()
        self.appDateTextField.textColor = .secondaryLabelColor
        self.externalUpdateLabel.font = Theme.Font.caption()
        self.externalUpdateLabel.textColor = .secondaryLabelColor
        self.updateButton.isProminent = true
        self.updateButton.font = .systemFont(ofSize: 13, weight: .semibold)

        self.appInfoBackgroundView.material = .contentBackground
        self.appInfoBackgroundView.wantsLayer = true
        self.appInfoBackgroundView.layer?.cornerRadius = Theme.Radius.panel
        self.appInfoBackgroundView.layer?.masksToBounds = true
        self.appInfoBackgroundView.layer?.borderWidth = 0.5
        self.appInfoBackgroundView.layer?.borderColor = Theme.Color.border.cgColor

        // The badge sits below the app name and above the version, where it reads as a subtitle.
        if let infoStack = self.appNameTextField.superview?.superview as? NSStackView {
			infoStack.insertArrangedSubview(self.sourceBadgeView, at: 1)
		}

        self.setupVersionCard()
        self.setupNotesHeader()
        self.sourceBadgeView.isPill = true
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        
        if self.appInfoTopConstraint == nil, let headerView = self.appInfoBackgroundView, let contentLayoutGuide = self.view.window?.contentLayoutGuide {
		for constraint in self.view.constraints where (constraint.firstItem === headerView && constraint.firstAttribute == .top) || (constraint.secondItem === headerView && constraint.secondAttribute == .top) {
			constraint.isActive = false
		}

		let headerTop = NSLayoutConstraint(item: headerView, attribute: .top, relatedBy: .equal, toItem: contentLayoutGuide, attribute: .top, multiplier: 1.0, constant: appInfoTopSpacing)
		headerTop.isActive = true
		self.appInfoTopConstraint = headerTop
	}

	if self.appInfoContentTopConstraint == nil, let headerView = self.appInfoBackgroundView, let contentView = self.appInfoContentView {
		let contentTop = contentView.topAnchor.constraint(equalTo: headerView.topAnchor, constant: appInfoContentSpacing)
		contentTop.isActive = true
		self.appInfoContentTopConstraint = contentTop
	}

		self.setEmptyState()
	}

	/// Builds the separate version card below the app identity row.
	private func setupVersionCard() {
		if let infoStack = self.appVersionTextField.superview as? NSStackView {
			infoStack.removeArrangedSubview(self.appVersionTextField)
			self.appVersionTextField.removeFromSuperview()
		}

		self.versionEyebrowLabel.attributedStringValue = NSAttributedString(
			string: NSLocalizedString("VersionEyebrow", value: "VERSION", comment: "Small uppercase label above the version numbers."),
			attributes: [
				.font: NSFont.systemFont(ofSize: 10, weight: .semibold),
				.foregroundColor: NSColor.tertiaryLabelColor,
				.kern: 0.6
			]
		)
		self.versionEyebrowLabel.maximumNumberOfLines = 1

		self.versionNoteLabel.font = .systemFont(ofSize: 10, weight: .semibold)
		self.versionNoteLabel.textColor = Theme.Color.accent
		self.versionNoteLabel.alignment = .right
		self.versionNoteLabel.setContentHuggingPriority(.required, for: .horizontal)
		self.appVersionTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		self.appVersionTextField.lineBreakMode = .byTruncatingTail

		self.versionCardView.translatesAutoresizingMaskIntoConstraints = false
		self.versionCardView.wantsLayer = true
		self.versionCardView.layer?.cornerRadius = Theme.Radius.card
		self.versionCardView.layer?.masksToBounds = true
		self.versionCardView.layer?.borderWidth = 0.5

		let versionStack = NSStackView(views: [self.versionEyebrowLabel, self.appVersionTextField])
		versionStack.orientation = .vertical
		versionStack.alignment = .leading
		versionStack.spacing = 2
		versionStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

		let stack = NSStackView(views: [versionStack, self.versionNoteLabel])
		stack.orientation = .horizontal
		stack.alignment = .centerY
		stack.spacing = Theme.Spacing.medium
		stack.translatesAutoresizingMaskIntoConstraints = false
		self.versionCardView.addSubview(stack)

		NSLayoutConstraint.activate([
			stack.leadingAnchor.constraint(equalTo: self.versionCardView.leadingAnchor, constant: 16),
			stack.trailingAnchor.constraint(equalTo: self.versionCardView.trailingAnchor, constant: -16),
			stack.topAnchor.constraint(equalTo: self.versionCardView.topAnchor, constant: 10),
			stack.bottomAnchor.constraint(equalTo: self.versionCardView.bottomAnchor, constant: -10),
			self.versionCardView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
		])

		self.appInfoBackgroundView.addSubview(self.versionCardView)
		for constraint in self.appInfoBackgroundView.constraints where (constraint.firstItem === self.appInfoContentView && constraint.firstAttribute == .bottom) || (constraint.secondItem === self.appInfoContentView && constraint.secondAttribute == .bottom) {
			constraint.isActive = false
		}

		NSLayoutConstraint.activate([
			self.versionCardView.leadingAnchor.constraint(equalTo: self.appInfoBackgroundView.leadingAnchor, constant: 24),
			self.versionCardView.trailingAnchor.constraint(equalTo: self.appInfoBackgroundView.trailingAnchor, constant: -24),
			self.versionCardView.topAnchor.constraint(equalTo: self.appInfoContentView.bottomAnchor, constant: 16),
			self.versionCardView.bottomAnchor.constraint(equalTo: self.appInfoBackgroundView.bottomAnchor, constant: -24)
		])
	}

	/// Builds the release-notes title and badge above the notes card.
	private func setupNotesHeader() {
		self.notesTitleLabel.stringValue = NSLocalizedString("ReleaseNotesTitle", value: "Release notes", comment: "Title above the release-notes card.")
		self.notesTitleLabel.font = Theme.Font.section()
		self.notesTitleLabel.textColor = .labelColor

		self.notesBadgeLabel.stringValue = NSLocalizedString("GeneralChangelogBadge", value: "General changelog", comment: "Badge shown when release notes come from a general changelog.")
		self.notesBadgeLabel.font = .systemFont(ofSize: 10, weight: .semibold)
		self.notesBadgeLabel.textColor = Theme.Color.accent
		self.notesBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
		self.notesBadgeView.wantsLayer = true
		self.notesBadgeView.layer?.cornerRadius = 12
		self.notesBadgeView.layer?.masksToBounds = true
		self.notesBadgeView.addSubview(self.notesBadgeLabel)
		NSLayoutConstraint.activate([
			self.notesBadgeLabel.leadingAnchor.constraint(equalTo: self.notesBadgeView.leadingAnchor, constant: 9),
			self.notesBadgeLabel.trailingAnchor.constraint(equalTo: self.notesBadgeView.trailingAnchor, constant: -9),
			self.notesBadgeLabel.topAnchor.constraint(equalTo: self.notesBadgeView.topAnchor, constant: 5),
			self.notesBadgeLabel.bottomAnchor.constraint(equalTo: self.notesBadgeView.bottomAnchor, constant: -5)
		])

		let spacer = NSView()
		spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
		self.notesHeaderView.orientation = .horizontal
		self.notesHeaderView.alignment = .centerY
		self.notesHeaderView.spacing = Theme.Spacing.medium
		self.notesHeaderView.distribution = .fill
		self.notesHeaderView.translatesAutoresizingMaskIntoConstraints = false
		self.notesHeaderView.addArrangedSubview(self.notesTitleLabel)
		self.notesHeaderView.addArrangedSubview(spacer)
		self.notesHeaderView.addArrangedSubview(self.notesBadgeView)
		self.notesHeaderView.isHidden = true

		self.view.addSubview(self.notesHeaderView, positioned: .above, relativeTo: self.appInfoBackgroundView)
		NSLayoutConstraint.activate([
			self.notesHeaderView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor, constant: 34),
			self.notesHeaderView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor, constant: -34),
			self.notesHeaderView.topAnchor.constraint(equalTo: self.appInfoBackgroundView.bottomAnchor, constant: 24),
			self.notesHeaderView.heightAnchor.constraint(equalToConstant: 24)
		])

		self.notesCardBackgroundView.translatesAutoresizingMaskIntoConstraints = false
		self.notesCardBackgroundView.wantsLayer = true
		self.notesCardBackgroundView.layer?.cornerRadius = Theme.Radius.card
		self.notesCardBackgroundView.layer?.masksToBounds = true
		self.notesCardBackgroundView.layer?.borderWidth = 0.5
		self.notesCardBackgroundView.isHidden = true
		self.view.addSubview(self.notesCardBackgroundView, positioned: .below, relativeTo: self.notesHeaderView)
		NSLayoutConstraint.activate([
			self.notesCardBackgroundView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor, constant: 20),
			self.notesCardBackgroundView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor, constant: -20),
			self.notesCardBackgroundView.topAnchor.constraint(equalTo: self.notesHeaderView.bottomAnchor, constant: 12),
			self.notesCardBackgroundView.bottomAnchor.constraint(equalTo: self.view.bottomAnchor, constant: -20)
		])
	}

	/// Resolves the window background against the current appearance.
	private func updateBackgroundColor() {
		self.view.effectiveAppearance.performAsCurrentDrawingAppearance {
			self.view.layer?.backgroundColor = Theme.Color.windowBackground.cgColor
			self.appInfoBackgroundView.layer?.borderColor = Theme.Color.border.cgColor
			self.versionCardView.layer?.backgroundColor = Theme.Color.surface.cgColor
			self.versionCardView.layer?.borderColor = Theme.Color.border.cgColor
			self.notesBadgeView.layer?.backgroundColor = Theme.Color.accentSoft.cgColor
			self.notesCardBackgroundView.layer?.backgroundColor = Theme.Color.surface.cgColor
			self.notesCardBackgroundView.layer?.borderColor = Theme.Color.border.cgColor
		}
	}
	
    
    
    // MARK: - Actions
    
    @objc func update(_ sender: NSButton) {
        self.app?.performUpdate()
    }
	
	@objc func cancelUpdate(_ sender: NSButton) {
		self.app?.cancelUpdate()
	}
    
    
    // MARK: - Display Methods
    
    /**
     Loads the content of the URL and displays them
     - parameter content: The content to be displayed
     */
	func display(releaseNotesFor app: App?) {
		guard let app = app else {
			self.setEmptyState()
			return
		}
		
        self.display(app)

		// Delay the loading screen to avoid flickering
		let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { (_) in
			self.loadContent(.loading)
		}
		releaseNotesProvider.releaseNotes(for: app) { result in
			timer.invalidate()

			switch result {
				case .success(let releaseNotes):
					self.update(with: releaseNotes)
					// Only a rolling changelog gets the badge, not every text note.
					self.notesBadgeView.isHidden = !self.releaseNotesProvider.isGenericChangelog(for: app)
				case .failure(let error):
					// Only notes loaded from a page can succeed on a second try, so only then a retry
					// and the page itself are offered. Apps without notes get neither.
					var pageURL: URL?
					if case .url(let url)? = app.releaseNotes, ["http", "https"].contains(url.scheme?.lowercased()) {
						pageURL = url
					}
					let retry: (() -> Void)? = pageURL == nil ? nil : { self.display(releaseNotesFor: app) }
					self.show(error, retry: retry, openURL: pageURL)
			}
		}
    }
	
    
    // MARK: - User Interface Stuff
	
	/// Date formatter used to display the apps update date.
	private lazy var appDateFormatter: DateFormatter = {
		let dateFormatter = DateFormatter()
		dateFormatter.dateStyle = .long
		dateFormatter.timeStyle = .none
		
		return dateFormatter
	}()
    
    private func display(_ app: App) {
		// Update header
        self.appInfoBackgroundView.isHidden = false
        self.app = app
        self.appNameTextField.stringValue = app.name
        self.appNameTextField.toolTip = app.name
        
		// Version Information
		if let versionInformation = app.localizedVersionInformation {
			self.appVersionTextField.stringValue = versionInformation.compact(updateAvailable: app.updateAvailable)
		}
		self.versionNoteLabel.stringValue = Self.versionNote(for: app)
		
		// Support state
		self.supportStateButton.isHidden = !(AppListSettings.shared.includeUnsupportedApps || AppListSettings.shared.includeAppsWithLimitedSupport)
		if !self.supportStateButton.isHidden {
			self.supportStateButton.title = app.source.supportState.compactLabel
			self.supportStateButton.image = app.source.supportState.statusImage
		}

		// Source badge
		self.sourceBadgeView.configure(with: app.source)
		self.sourceBadgeView.isHidden = app.source == .vendor
		
		// Icon
		IconCache.shared.icon(for: app) { [weak self] (image) in
			// The icon can arrive after another app was selected.
			guard let self, self.app?.identifier == app.identifier else { return }
			self.appIconImageView.image = image
		}
		
		// Date
		if let date = app.latestUpdateDate {
            self.appDateTextField.stringValue = appDateFormatter.string(from: date)
            self.appDateTextField.isHidden = false
        } else {
            self.appDateTextField.isHidden = true
        }
		
		// Update Action
		if app.updateAvailable, let name = app.externalUpdaterName {
			externalUpdateLabel.stringValue = String(format: NSLocalizedString("ExternalUpdateActionWithAppName", comment: "An explanatory text indicating where the update will be performed. The placeholder will be filled with the name of the external updater (App Store, App Name). The text will appear below the Update button, so that it reads: \"Update in XY\""), name)
		} else {
			externalUpdateLabel.stringValue = ""
		}
        
        
        self.updateInsets()
    }
	
	private func setEmptyState() {
		self.app = nil
		
		// Prepare for empty state
		let error = LatestError.custom(title: NSLocalizedString("NoAppSelectedTitle", comment: "Title of release notes empty state"),
									   description: NSLocalizedString("NoAppSelectedDescription", comment: "Description of release notes empty state"))
		self.show(error)

		self.appInfoBackgroundView.isHidden = true
	}
        
	private func loadContent(_ type: ReleaseNotesContent.ContentType) {
        // Remove the old content
        if let oldController = self.content?.controller {
            oldController.view.removeFromSuperview()
            oldController.removeFromParent()
        }
            
        self.initializeContent(of: type)
        
        guard let controller = self.content?.controller else { return }
        let view = controller.view
		let showsApp = self.app != nil
		let showsNotesHeader = showsApp && type == .text
		self.notesHeaderView.isHidden = !showsNotesHeader
		self.notesCardBackgroundView.isHidden = !showsNotesHeader
        
		self.addChild(controller)
		let relativeView = showsNotesHeader ? self.notesCardBackgroundView : self.appInfoBackgroundView
		self.view.addSubview(view, positioned: .above, relativeTo: relativeView)
        view.translatesAutoresizingMaskIntoConstraints = false
        
		let topAnchor: NSLayoutYAxisAnchor
		let topConstant: CGFloat
		if showsNotesHeader {
			topAnchor = self.notesHeaderView.bottomAnchor
			topConstant = 12
		} else if showsApp {
			topAnchor = self.appInfoBackgroundView.bottomAnchor
			topConstant = appInfoContentSpacing
		} else {
			topAnchor = self.view.topAnchor
			topConstant = 0
		}
		let horizontalInset: CGFloat = showsApp ? 20 : 0
		let bottomInset: CGFloat = showsApp ? 20 : 0
		
		var constraints = [NSLayoutConstraint]()

		constraints.append(topAnchor.constraint(equalTo: view.topAnchor, constant: topConstant))
        constraints.append(self.view.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -bottomInset))
        constraints.append(self.view.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontalInset))
        constraints.append(self.view.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -horizontalInset))
        
        NSLayoutConstraint.activate(constraints)
		
		self.updateInsets()
		self.onKeyViewLoopChange?()
    }
        
    private func initializeContent(of type: ReleaseNotesContent.ContentType) {
        switch type {
        case .loading:
            let controller = ReleaseNotesLoadingViewController.fromStoryboard()
            self.content = .loading(controller)
        case .error:
            let controller = ReleaseNotesErrorViewController.fromStoryboard()
            self.content = .error(controller)
        case .text:
            let controller = ReleaseNotesTextViewController.fromStoryboard()
            self.content = .text(controller)
        }
    }
    
    /// This method unwraps the data into a string, that is then formatted and displayed.
	///
	/// - parameter data: The data to be displayed. It has to be some text or HTML, other types of data will result in an error message displayed to the user
    private func update(with string: NSAttributedString) {
        self.loadContent(.text)
        self.content?.textController?.set(string)
        self.updateInsets()
    }
    
    /// Updates the top inset of the release notes scrollView.
    private func updateInsets() {
		self.content?.textController?.updateInsets(with: 0)
    }
    
    /// Switches the content to error and displays the localized error
	/// The note in the version card. "Up to date" is only claimed after a check found the current version.
	static func versionNote(for app: App) -> String {
		if app.updateAvailable {
			return NSLocalizedString("NewVersionReady", value: "New version ready", comment: "Note in the version card when an update is available.")
		}
		if app.remoteVersion != nil {
			return NSLocalizedString("VersionCurrent", value: "Up to date", comment: "Note in the version card when the installed app is current.")
		}
		if let error = app.error, !UpdateCheckCoordinator.isExpectedNonResult(error) {
			return NSLocalizedString("VersionCheckFailed", value: "Could not check", comment: "Note in the version card when the update check for the app failed.")
		}
		return NSLocalizedString("VersionNotChecked", value: "Not checked", comment: "Note in the version card for apps Latest cannot check, e.g. Mac App Store apps.")
	}

    private func show(_ error: Error, retry: (() -> Void)? = nil, openURL: URL? = nil) {
        self.loadContent(.error)
        self.content?.errorController?.show(error, retry: retry, openURL: openURL)
        self.onKeyViewLoopChange?()
    }
	
	// MARK: - Navigation
	
	override func prepare(for segue: NSStoryboardSegue, sender: Any?) {
		switch segue.identifier {
		case "presentSupportStateInfo":
			// An unexpected destination only means the info popover is not shown.
			guard let controller = segue.destinationController as? SupportStatusInfoViewController else { return }
			controller.app = self.app
		default:
			break
		}
	}
	    
}
