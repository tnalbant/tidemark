//
//  UpdateCell.swift
//  Latest
//
//  Created by Max Langer on 26.02.17.
//  Copyright © 2017 Max Langer. All rights reserved.
//

import Cocoa

/**
 The cell that is used in the list of available updates
 */
class UpdateCell: NSTableCellView {
	
	// MARK: - View Lifecycle
	
	/// The label displaying the current version of the app
	@IBOutlet private weak var nameTextField: NSTextField!

    /// The label displaying the current version of the app
    @IBOutlet private weak var currentVersionTextField: NSTextField!
    
    /// The label displaying the newest version available for the app
    @IBOutlet private weak var newVersionTextField: NSTextField!
	
	/// The stack view holding the cells contents.
	@IBOutlet private weak var contentStackView: NSStackView!
	
	/// Label displaying the last modified/update date for the app.
	@IBOutlet private weak var dateTextField: NSTextField!

	/// Separator between the version and the date in a row.
	private let metadataSeparatorLabel = NSTextField(labelWithString: "•")
	
	/// The button handling the update of the app.
	@IBOutlet private weak var updateButton: UpdateButton!
	
	/// Legacy support indicator kept for the storyboard connection. The badge shows the dot now.
	@IBOutlet private weak var supportStateImageView: NSImageView!

	// MARK: - View Lifecycle

	override func awakeFromNib() {
		super.awakeFromNib()

		self.nameTextField.font = Theme.Font.rowTitle()
		self.currentVersionTextField.font = Theme.Font.numeric()
		self.currentVersionTextField.textColor = .secondaryLabelColor
		self.newVersionTextField.font = Theme.Font.numeric()
		self.newVersionTextField.textColor = .secondaryLabelColor
		self.dateTextField.font = Theme.Font.caption()
		self.dateTextField.textColor = .tertiaryLabelColor
		self.metadataSeparatorLabel.font = Theme.Font.caption()
		self.metadataSeparatorLabel.textColor = .tertiaryLabelColor

		// The support indicator now lives in the detail header, so the old dot column is unused.
		self.supportStateImageView.isHidden = true

		// Updating stays a deliberate action in the detail pane; repeating it on every row
		// crowds the compact sidebar and competes with the app metadata.
		self.updateButton.showActionButton = false
		self.updateButton.isHidden = true
		self.setupInlineMetadata()
	}

	/// Puts the version and date on one quiet metadata line below the app name.
	private func setupInlineMetadata() {
		guard let middleStack = self.nameTextField.superview as? NSStackView,
			  let trailingStack = self.dateTextField.superview as? NSStackView else { return }

		trailingStack.removeArrangedSubview(self.dateTextField)
		self.dateTextField.removeFromSuperview()

		middleStack.removeArrangedSubview(self.currentVersionTextField)
		self.currentVersionTextField.removeFromSuperview()

		let metadataStack = NSStackView(views: [
			self.currentVersionTextField,
			self.metadataSeparatorLabel,
			self.dateTextField
		])
		metadataStack.orientation = .horizontal
		metadataStack.alignment = .firstBaseline
		metadataStack.spacing = 6
		metadataStack.detachesHiddenViews = true
		metadataStack.translatesAutoresizingMaskIntoConstraints = false

		self.currentVersionTextField.setContentHuggingPriority(.required, for: .horizontal)
		self.currentVersionTextField.setContentCompressionResistancePriority(.required, for: .horizontal)
		self.metadataSeparatorLabel.setContentHuggingPriority(.required, for: .horizontal)
		self.metadataSeparatorLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
		self.dateTextField.setContentHuggingPriority(.defaultLow, for: .horizontal)
		self.dateTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		self.dateTextField.lineBreakMode = .byTruncatingTail
		self.dateTextField.maximumNumberOfLines = 1
		self.metadataSeparatorLabel.isHidden = true

		middleStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		metadataStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
		metadataStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		middleStack.insertArrangedSubview(metadataStack, at: 1)
	}
	
	
	// MARK: - Update Progress
	
	/// The app represented by this cell
	var app: App? {
		didSet {
			self.updateContents()
		}
	}
	
	var filterQuery: String? {
		didSet {
			if filterQuery != oldValue {
				self.updateTitle()
			}
		}
	}
	
	
	// MARK: - Utilities
	
	/// A date formatter for preparing the update date.
	private lazy var dateFormatter: DateFormatter = {
		let dateFormatter = DateFormatter()
		dateFormatter.timeStyle = .none
		dateFormatter.dateStyle = .short
		dateFormatter.doesRelativeDateFormatting = true
		
		return dateFormatter
	}()
	
	private func updateContents() {
		guard let app = self.app, let versionInformation = app.localizedVersionInformation else { return }
		
		self.updateTitle()
		self.nameTextField.toolTip = app.error?.localizedDescription
		self.nameTextField.setAccessibilityHelp(app.error?.localizedDescription)
		
		// Update the contents of the cell
		self.currentVersionTextField.stringValue = versionInformation.compact(updateAvailable: app.updateAvailable)
		self.newVersionTextField.stringValue = ""
		self.newVersionTextField.isHidden = true
		self.currentVersionTextField.toolTip = app.source == .homebrew && app.usesBuiltInUpdater
			? NSLocalizedString("HomebrewBuiltInUpdateHint", value: "Tidemark installs this update directly through Homebrew.", comment: "Tooltip explaining an in-app Homebrew update.")
			: nil
        
		// Show the release date when the source provides one, otherwise the date this version was
		// first seen here. Installed apps have no update date; showing their first-seen date would
		// read like a release date, so the column stays empty for them.
		if app.updateAvailable {
			if let releaseDate = app.latestUpdateDate {
				self.dateTextField.toolTip = NSLocalizedString("ReleaseDateTooltip", value: "Release date", comment: "Tooltip for a date supplied by the update source.")
				self.dateTextField.setAccessibilityHelp(self.dateTextField.toolTip)
				self.dateTextField.stringValue = dateFormatter.string(from: releaseDate)
			} else if let firstSeenDate = app.firstSeenDate {
				self.dateTextField.toolTip = NSLocalizedString("FirstSeenDateTooltip", comment: "Tooltip of the date column, shown when the update source does not provide a release date and the date therefore marks when the update was first seen.")
				self.dateTextField.setAccessibilityHelp(self.dateTextField.toolTip)
				self.dateTextField.stringValue = dateFormatter.string(from: firstSeenDate)
			} else {
				self.dateTextField.toolTip = nil
				self.dateTextField.setAccessibilityHelp(nil)
				self.dateTextField.stringValue = ""
			}
		} else {
			self.dateTextField.toolTip = nil
			self.dateTextField.setAccessibilityHelp(nil)
			self.dateTextField.stringValue = ""
		}

		self.metadataSeparatorLabel.isHidden = self.dateTextField.stringValue.isEmpty
		self.dateTextField.isHidden = self.dateTextField.stringValue.isEmpty
	}

	private func updateTitle() {
		self.nameTextField.attributedStringValue = self.app?.highlightedName(for: self.filterQuery) ?? NSAttributedString()
	}
}
