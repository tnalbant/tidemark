//
//  ReleaseNotesTextView.swift
//  Latest
//

import SwiftUI

/// Selectable release notes which take the height their text needs, so the whole detail column scrolls.
struct ReleaseNotesTextView: NSViewRepresentable {
	let text: NSAttributedString
	/// The height to show for the height the whole text needs.
	var shownHeight: (CGFloat) -> CGFloat = { $0 }
	/// Reports the height the whole text needs.
	var onFullHeight: ((CGFloat) -> Void)?

	static func makeTextView() -> NSTextView {
		let view = NSTextView(usingTextLayoutManager: false)
		view.isEditable = false
		view.isSelectable = true
		view.drawsBackground = false
		view.textContainerInset = .zero
		view.textContainer?.lineFragmentPadding = 0
		view.textContainer?.widthTracksTextView = true
		view.isVerticallyResizable = false
		view.isHorizontallyResizable = false
		// Text beyond the shown height must not be drawn, and not take clicks meant for what follows.
		view.clipsToBounds = true
		view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
		return view
	}

	/// Remembers what the view shows, so a refresh with the same text keeps the reader's selection.
	final class Coordinator {
		var text: NSAttributedString?
		var width: CGFloat = 0
		var reportedHeight: CGFloat?
	}

	/// Shows the text in the view at the given width and returns the size it needs.
	@discardableResult
	static func fit(_ view: NSTextView, to text: NSAttributedString, width: CGFloat, shown: Coordinator? = nil) -> CGSize {
		guard let storage = view.textStorage, let container = view.textContainer, let layout = view.layoutManager else { return .zero }
		let isSameText = shown?.text.map { $0 === text || $0.isEqual(to: text) } ?? false
		if !isSameText || shown?.width != width {
			let selection = view.selectedRanges
			storage.setAttributedString(Self.scalingImages(in: text, to: width))
			// Scaling images keeps the text length, so the selection still points at the same words.
			if isSameText {
				view.selectedRanges = selection.filter { NSMaxRange($0.rangeValue) <= storage.length }
			}
			shown?.text = text
			shown?.width = width
		}
		view.setFrameSize(NSSize(width: width, height: view.frame.height))
		container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
		layout.ensureLayout(for: container)
		let used = layout.usedRect(for: container)
		return CGSize(width: width, height: ceil(used.height))
	}

	private static func scalingImages(in text: NSAttributedString, to width: CGFloat) -> NSAttributedString {
		let result = NSMutableAttributedString(attributedString: text)
		result.enumerateAttribute(.attachment, in: NSRange(location: 0, length: result.length)) { value, range, _ in
			guard let attachment = value as? NSTextAttachment else { return }
			var size = attachment.bounds.size
			if size == .zero {
				size = attachment.image?.size
					?? attachment.fileWrapper?.regularFileContents.flatMap { NSImage(data: $0)?.size }
					?? .zero
			}
			guard size.width > width else { return }
			// The original attachment is shared with the cache, so a scaled copy replaces it.
			let scaled = NSTextAttachment()
			scaled.fileWrapper = attachment.fileWrapper
			scaled.image = attachment.image ?? attachment.fileWrapper?.regularFileContents.flatMap { NSImage(data: $0) }
			scaled.bounds = NSRect(x: 0, y: 0, width: width, height: size.height * width / size.width)
			result.addAttribute(.attachment, value: scaled, range: range)
		}
		return result
	}

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeNSView(context: Context) -> NSTextView {
		Self.makeTextView()
	}

	func updateNSView(_ view: NSTextView, context: Context) {
		let width = view.frame.width
		if width > 0 {
			Self.fit(view, to: self.text, width: width, shown: context.coordinator)
		}
	}

	func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
		guard let width = proposal.width, width > 0, width.isFinite else { return nil }
		let size = Self.fit(nsView, to: self.text, width: width, shown: context.coordinator)
		if let onFullHeight, context.coordinator.reportedHeight != size.height {
			context.coordinator.reportedHeight = size.height
			// The views must not change their state while they are laid out.
			DispatchQueue.main.async { onFullHeight(size.height) }
		}
		return CGSize(width: size.width, height: self.shownHeight(size.height))
	}
}
