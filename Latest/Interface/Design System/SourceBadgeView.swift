//
//  SourceBadgeView.swift
//  Latest
//

import AppKit

/// A small label showing where an app is updated from.
///
/// The badge is deliberately plain: it uses the secondary label color so that it reads as
/// additional information instead of competing with the app name.
final class SourceBadgeView: NSStackView {

	private let label = NSTextField(labelWithString: "")
	private let statusDot = NSImageView()

	/// The source currently shown.
	private(set) var source: App.Source = .none

	var isPill: Bool = false {
		didSet {
			self.edgeInsets = self.isPill ? NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8) : NSEdgeInsets()
			self.updateAppearance()
		}
	}

	private var appearanceObservation: NSKeyValueObservation?

	init() {
		super.init(frame: .zero)

		self.orientation = .horizontal
		self.alignment = .centerY
		self.spacing = Theme.Spacing.extraSmall
		self.detachesHiddenViews = true
		self.translatesAutoresizingMaskIntoConstraints = false
		self.wantsLayer = true
		self.layer?.cornerRadius = Theme.Radius.badge
		self.layer?.borderWidth = 0.5
		self.updateAppearance()
		self.appearanceObservation = self.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
			self?.updateAppearance()
		}

		self.label.font = Theme.Font.caption()
		self.label.textColor = .secondaryLabelColor
		self.label.lineBreakMode = .byTruncatingTail
		self.addArrangedSubview(self.label)

		self.statusDot.imageScaling = .scaleProportionallyDown
		self.statusDot.translatesAutoresizingMaskIntoConstraints = false
		self.statusDot.isHidden = true
		self.statusDot.setAccessibilityHidden(true)
		self.addArrangedSubview(self.statusDot)
		NSLayoutConstraint.activate([
			self.statusDot.widthAnchor.constraint(equalToConstant: 12),
			self.statusDot.heightAnchor.constraint(equalToConstant: 12)
		])
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	private func updateAppearance() {
		self.effectiveAppearance.performAsCurrentDrawingAppearance {
			self.layer?.backgroundColor = self.isPill ? Theme.Color.raisedSurface.cgColor : nil
			self.layer?.borderColor = self.isPill ? Theme.Color.border.cgColor : nil
		}
	}

	/// Shows the given source, or hides the badge if the source is unknown.
	///
	/// Pass `showsSupportState` to append a status dot when the source is not fully supported.
	func configure(with source: App.Source, showsSupportState: Bool = false) {
		self.source = source
		guard let name = source.badgeName else {
			self.isHidden = true
			return
		}

		self.isHidden = false
		self.label.stringValue = name
		self.label.setAccessibilityLabel(name)

		let showsDot = showsSupportState && source.supportState != .full
		self.statusDot.isHidden = !showsDot
		if showsDot {
			self.statusDot.image = source.supportState.statusImage
			self.statusDot.toolTip = source.supportState.label
			self.statusDot.setAccessibilityLabel(source.supportState.label)
			self.statusDot.setAccessibilityHidden(false)
		}
	}

}