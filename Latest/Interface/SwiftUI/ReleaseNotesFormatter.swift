//
//  ReleaseNotesFormatter.swift
//  Latest
//

import AppKit

/// Makes release notes look uniform. Custom fonts and colors are removed; bold, italic and links are preserved.
enum ReleaseNotesFormatter {
	static func format(_ attributedString: NSAttributedString) -> NSAttributedString {
		let string = NSMutableAttributedString(attributedString: attributedString)
		let textRange = NSRange(location: 0, length: attributedString.length)
		let defaultFont = Theme.Font.body()

		string.removeAttribute(.foregroundColor, range: textRange)
		string.addAttribute(.foregroundColor, value: NSColor.labelColor, range: textRange)
		string.removeAttribute(.backgroundColor, range: textRange)
		string.removeAttribute(.shadow, range: textRange)
		string.removeAttribute(.font, range: textRange)
		string.addAttribute(.font, value: defaultFont, range: textRange)

		attributedString.enumerateAttribute(.font, in: textRange, options: .reverse) { fontObject, range, _ in
			guard let font = fontObject as? NSFont else { return }
			let traits = font.fontDescriptor.symbolicTraits
			let isHeading = traits.contains(.bold) || font.pointSize >= defaultFont.pointSize * 1.25
			let baseFont = isHeading ? Theme.Font.section() : defaultFont
			let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits.intersection([.bold, .italic]))
			if let font = NSFont(descriptor: descriptor, size: baseFont.pointSize) {
				string.addAttribute(.font, value: font, range: range)
			}
		}

		ReleaseNotesSanitizer.removeDisallowedLinks(from: string)
		string.enumerateAttribute(.link, in: textRange) { value, range, _ in
			if value != nil {
				string.addAttribute(.foregroundColor, value: Theme.Color.accentText, range: range)
			}
		}
		return string
	}
}
