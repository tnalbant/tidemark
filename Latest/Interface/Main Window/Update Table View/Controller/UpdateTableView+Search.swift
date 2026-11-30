//
//  UpdateTableView+Search.swift
//  Latest
//
//  Created by Max Langer on 27.12.18.
//  Copyright © 2018 Max Langer. All rights reserved.
//

import AppKit

/// Custom search field subclass that resigns first responder on ESC
class UpdateSearchField: NSSearchField {

	override func cancelOperation(_ sender: Any?) {
		self.window?.makeFirstResponder(nil)
	}

}

/// A filter chip with comfortable horizontal padding around its title.
private final class FilterButton: NSButton {
	override var intrinsicContentSize: NSSize {
		var size = super.intrinsicContentSize
		size.width += 14
		size.height = 28
		return size
	}
}

/// The compact Quiet Pro scope selector above the app list.
final class ListFilterControl: NSView {

	private let stackView = NSStackView()
	private var buttons: [NSButton] = []

	var selectedFilter: AppListSnapshot.ListFilter = .all {
		didSet {
			self.updateSelection()
			self.onSelection?(self.selectedFilter)
		}
	}

	var onSelection: ((AppListSnapshot.ListFilter) -> Void)?

	init() {
		super.init(frame: .zero)

		self.translatesAutoresizingMaskIntoConstraints = false
		self.stackView.orientation = .horizontal
		self.stackView.alignment = .centerY
		self.stackView.spacing = 4
		self.stackView.translatesAutoresizingMaskIntoConstraints = false
		self.addSubview(self.stackView)

		for filter in AppListSnapshot.ListFilter.allCases {
			let button = FilterButton(title: filter.title, target: self, action: #selector(selectFilter(_:)))
			button.setButtonType(.momentaryChange)
			button.isBordered = false
			button.font = .systemFont(ofSize: 12, weight: .medium)
			button.tag = filter.rawValue
			button.setContentHuggingPriority(.required, for: .horizontal)
			button.setContentCompressionResistancePriority(.required, for: .horizontal)
			// The chips act as a radio group, so assistive technologies announce which scope is active.
			button.setAccessibilityRole(.radioButton)
			button.setAccessibilityLabel(filter.title)
			self.stackView.addArrangedSubview(button)
			self.buttons.append(button)
		}

		self.setAccessibilityElement(true)
		self.setAccessibilityRole(.radioGroup)
		self.setAccessibilityLabel(NSLocalizedString("ListFilterAccessibilityLabel", value: "Show apps", comment: "Accessibility label of the group of filter chips above the app list."))

		NSLayoutConstraint.activate([
			self.stackView.leadingAnchor.constraint(equalTo: self.leadingAnchor),
			self.stackView.trailingAnchor.constraint(lessThanOrEqualTo: self.trailingAnchor),
			self.stackView.centerYAnchor.constraint(equalTo: self.centerYAnchor),
			self.heightAnchor.constraint(equalToConstant: 28)
		])

		self.updateSelection()
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override var intrinsicContentSize: NSSize {
		self.stackView.intrinsicContentSize
	}

	/// The chips in Tab order.
	var focusableViews: [NSView] {
		self.buttons
	}

	override func layout() {
		super.layout()
		self.needsDisplay = true
	}

	override func draw(_ dirtyRect: NSRect) {
		guard self.buttons.indices.contains(self.selectedFilter.rawValue) else { return }
		let button = self.buttons[self.selectedFilter.rawValue]
		let rect = button.frame.insetBy(dx: 0, dy: 2)
		let path = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)

		self.effectiveAppearance.performAsCurrentDrawingAppearance {
			Theme.Color.accentSoft.setFill()
			path.fill()
			Theme.Color.accent.withAlphaComponent(0.22).setStroke()
			path.lineWidth = 0.5
			path.stroke()
		}
	}

	@objc private func selectFilter(_ sender: NSButton) {
		guard let filter = AppListSnapshot.ListFilter(rawValue: sender.tag) else { return }
		self.selectedFilter = filter
	}

	private func updateSelection() {
		for (index, button) in self.buttons.enumerated() {
			let isSelected = index == self.selectedFilter.rawValue
			button.contentTintColor = isSelected ? Theme.Color.accentText : .secondaryLabelColor
			button.setAccessibilityValue(isSelected ? 1 : 0)
			button.setAccessibilitySelected(isSelected)
		}
		self.needsDisplay = true
	}
}

extension UpdateTableViewController {
	
	@IBAction func searchFieldTextDidChange(_ sender: NSSearchField) {
		var searchQuery: String? = sender.stringValue
		if sender.stringValue.isEmpty {
			searchQuery = nil
		}
		self.scheduleTableViewUpdate(with: self.snapshot.updated(with: searchQuery), animated: false)
		
		// Reload all visible lists
		self.scrubber?.reloadData()
	}
	
}
