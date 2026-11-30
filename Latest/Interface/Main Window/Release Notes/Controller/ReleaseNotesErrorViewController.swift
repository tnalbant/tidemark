//
//  ReleaseNotesErrorViewController.swift
//  Latest
//
//  Created by Max Langer on 12.08.18.
//  Copyright © 2018 Max Langer. All rights reserved.
//

import Cocoa

/// The controller presenting errors to the user
class ReleaseNotesErrorViewController: NSViewController {

    /// The textField holding the error title
    @IBOutlet private weak var titleTextField: NSTextField!
    
    /// The textField holding the error description
    @IBOutlet private weak var descriptionTextField: NSTextField!
 
	/// The action buttons currently available, in Tab order.
	private(set) var actionButtons: [NSButton] = []

	private var retryHandler: (() -> Void)?
	private var pageURL: URL?

	/// Updates the description of the error.
	///
	/// - Parameters:
	///   - error: The error to explain.
	///   - retry: When set, a "Try Again" button runs it.
	///   - openURL: When set, an "Open in Browser" button opens it.
    func show(_ error: Error, retry: (() -> Void)? = nil, openURL: URL? = nil) {
		if let localizedError = error as? LocalizedError, let failureReason = localizedError.failureReason {
			titleTextField.stringValue = localizedError.localizedDescription
			descriptionTextField.stringValue = failureReason
		} else {
			descriptionTextField.stringValue = error.localizedDescription
		}

		self.retryHandler = retry
		self.pageURL = openURL
		self.configureActions()
    }

	/// Builds the button row below the description, or removes it when there is nothing to offer.
	private func configureActions() {
		self.actionRow?.removeFromSuperview()
		self.actionRow = nil
		self.actionButtons = []

		var buttons = [NSButton]()
		if self.retryHandler != nil {
			buttons.append(NSButton(title: NSLocalizedString("RetryScanAction", value: "Try Again", comment: "Button that retries a failed or partial update check."), target: self, action: #selector(retry)))
		}
		if self.pageURL != nil {
			buttons.append(NSButton(title: NSLocalizedString("OpenInBrowserAction", value: "Open in Browser", comment: "Button that opens the release notes page in the default browser."), target: self, action: #selector(openInBrowser)))
		}
		guard !buttons.isEmpty, let stack = self.descriptionTextField.superview as? NSStackView else { return }

		buttons.forEach { $0.bezelStyle = .rounded }
		let row = NSStackView(views: buttons)
		row.orientation = .horizontal
		row.spacing = Theme.Spacing.small
		stack.addArrangedSubview(row)
		stack.setCustomSpacing(Theme.Spacing.large, after: self.descriptionTextField)
		self.actionRow = row
		self.actionButtons = buttons
	}

	private var actionRow: NSStackView?

	@objc private func retry() {
		self.retryHandler?()
	}

	@objc private func openInBrowser() {
		guard let url = self.pageURL else { return }
		NSWorkspace.shared.open(url)
	}
    
}

extension ReleaseNotesErrorViewController: ReleaseNotesContentProtocol {
    
    typealias ReleaseNotesContentController = ReleaseNotesErrorViewController
    
    static var StoryboardIdentifier: String {
        return "ReleaseNotesErrorViewControllerIdentifier"
    }
    
}
