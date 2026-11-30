//
//  ReleaseNotesContentViewController.swift
//  Latest
//
//  Created by Max Langer on 12.08.18.
//  Copyright © 2018 Max Langer. All rights reserved.
//

import Cocoa

fileprivate let ReleaseNotesTextParagraphCellIdentifier = NSUserInterfaceItemIdentifier(rawValue: "ReleaseNotesTextParagraphCellIdentifier")

/// The controller displaying the actual release notes
class ReleaseNotesTextViewController: NSViewController {

	/// The inset of the text
	let contentInset: CGFloat = 24
	private let verticalContentInset: CGFloat = 20
	private var appearanceObservation: NSKeyValueObservation?

    /// The view displaying the release notes
    @IBOutlet var textView: NSTextView!

	override func viewDidLoad() {
		super.viewDidLoad()

		self.view.wantsLayer = true
		self.view.layer?.cornerRadius = Theme.Radius.card
		self.view.layer?.masksToBounds = true
		self.view.layer?.borderWidth = 0.5
		self.textView.drawsBackground = false
		self.textView.enclosingScrollView?.drawsBackground = false
		(self.textView.enclosingScrollView?.contentView as? NSClipView)?.drawsBackground = false
		self.updateCardAppearance()
		self.appearanceObservation = self.view.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
			self?.updateCardAppearance()
		}
	}

	private func updateCardAppearance() {
		self.view.effectiveAppearance.performAsCurrentDrawingAppearance {
			self.view.layer?.backgroundColor = Theme.Color.surface.cgColor
			self.view.layer?.borderColor = Theme.Color.border.cgColor
		}
	}
    
    /// Updates the view with the given release notes
    func set(_ string: NSAttributedString) {
        // Format the release notes
        let text = self.format(string)
        
        self.textView.textStorage?.setAttributedString(text)
    }
    
    /// Updates the text views scroll insets
    func updateInsets(with inset: CGFloat) {
        let scrollView = self.textView.enclosingScrollView
        
        scrollView?.automaticallyAdjustsContentInsets = false
        scrollView?.contentInsets = NSEdgeInsetsMake(inset + verticalContentInset, contentInset, contentInset, contentInset)
		scrollView?.scrollerInsets = NSEdgeInsetsMake(-contentInset, -contentInset, -contentInset, -contentInset)
        
        self.view.layout()
        scrollView?.documentView?.scroll(CGPoint(x: 0, y: -inset * 2))
    }
    
    // MARK: - Private Methods
    
    /**
     This method modifies the release notes to make them look uniform.
     All custom fonts and font sizes are removed for a more unified look. Specific styles like bold or italic parts as well as links are preserved.
     - parameter attributedString: The string to be formatted
     - returns: The formatted string
     */
    private func format(_ attributedString: NSAttributedString) -> NSAttributedString {
        let string = NSMutableAttributedString(attributedString: attributedString)
        let textRange = NSMakeRange(0, attributedString.length)
        let defaultFont = Theme.Font.noteBody()
        
        // Fix foreground color
        string.removeAttribute(.foregroundColor, range: textRange)
        string.addAttribute(.foregroundColor, value: NSColor.labelColor, range: textRange)
		
		// Remove background color
		string.removeAttribute(.backgroundColor, range: textRange)
        
		// Remove shadows
		string.removeAttribute(.shadow, range: textRange)
		
        // Reset font
        string.removeAttribute(.font, range: textRange)
        string.addAttribute(.font, value: defaultFont, range: textRange)
        
        // Copy traits like italic and bold, and restore a clear heading/body hierarchy.
        attributedString.enumerateAttribute(NSAttributedString.Key.font, in: textRange, options: .reverse) { (fontObject, range, stopPointer) in
            guard let font = fontObject as? NSFont else { return }

            let traits = font.fontDescriptor.symbolicTraits
            let isHeading = traits.contains(.bold) || font.pointSize >= defaultFont.pointSize * 1.25
            let baseFont = isHeading ? Theme.Font.noteTitle() : defaultFont
            let fontDescriptor = baseFont.fontDescriptor.withSymbolicTraits(traits.intersection([.bold, .italic]))
			if let font = NSFont(descriptor: fontDescriptor, size: baseFont.pointSize) {
				string.addAttribute(.font, value: font, range: range)
			}
        }

		// Only web and mail links stay clickable; a `file:` or custom-scheme link would act on the Mac.
		ReleaseNotesSanitizer.removeDisallowedLinks(from: string)

		string.enumerateAttribute(.link, in: textRange) { value, range, _ in
			if value != nil {
				string.addAttribute(.foregroundColor, value: Theme.Color.accent, range: range)
			}
		}
        
        return string
    }
    
}

extension ReleaseNotesTextViewController: ReleaseNotesContentProtocol {
    
    typealias ReleaseNotesContentController = ReleaseNotesTextViewController
    
    static var StoryboardIdentifier: String {
        return "ReleaseNotesTextViewControllerIdentifier"
    }
    
}
