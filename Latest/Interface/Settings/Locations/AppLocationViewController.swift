//
//  AppDirectoryViewController.swift
//  Latest
//
//  Created by Max Langer on 29.02.24.
//  Copyright © 2024 Max Langer. All rights reserved.
//

import AppKit

/// View displaying a list of directories to be checked for apps with updates.
class AppDirectoryViewController: SettingsTabItemViewController, NSTableViewDataSource, NSTableViewDelegate {
	
	// MARK: - View Lifecycle
	
	@IBOutlet private weak var tableView: NSTableView!
	@IBOutlet private weak var actionControl: NSSegmentedControl!
	
	override func viewDidLoad() {
		super.viewDidLoad()
		tableView.gridStyleMask = []
		configureColumnHeaders()

		let directoryActionsHelp = NSLocalizedString("DirectoryActionsAccessibilityHelp", value: "Add or remove an application directory.", comment: "Accessibility help for the add/remove directory control.")
		actionControl.setAccessibilityLabel(NSLocalizedString("DirectoryActionsAccessibilityLabel", value: "Directory actions", comment: "Accessibility label for the add/remove directory control."))
		actionControl.setAccessibilityHelp(directoryActionsHelp)
		actionControl.toolTip = directoryActionsHelp

		let addTitle = NSLocalizedString("AddDirectoryAction", value: "Add directory", comment: "Accessible name and tooltip for adding an application directory.")
		let removeTitle = NSLocalizedString("RemoveDirectoryAction", value: "Remove selected directory", comment: "Accessible name and tooltip for removing an application directory.")
		actionControl.setToolTip(addTitle, forSegment: Action.add.rawValue)
		actionControl.setToolTip(removeTitle, forSegment: Action.delete.rawValue)
		actionControl.image(forSegment: Action.add.rawValue)?.accessibilityDescription = addTitle
		actionControl.image(forSegment: Action.delete.rawValue)?.accessibilityDescription = removeTitle
		validateButtons()
	}

	private func configureColumnHeaders() {
		guard let scrollView = tableView.enclosingScrollView,
			  let descriptionLabel = view.subviews.compactMap({ $0 as? NSTextField }).first else {
			return
		}

		for constraint in view.constraints where constraint.firstItem === scrollView && constraint.firstAttribute == .top {
			constraint.isActive = false
		}

		let locationHeader = NSTextField(labelWithString: NSLocalizedString("LocationColumnTitle", value: "Location", comment: "Header above the application directory names."))
		let countHeader = NSTextField(labelWithString: NSLocalizedString("AppCountColumnTitle", value: "App count", comment: "Header above the application counts."))
		locationHeader.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
		countHeader.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
		locationHeader.textColor = .secondaryLabelColor
		countHeader.textColor = .secondaryLabelColor
		countHeader.alignment = .right

		let headerRow = NSStackView(views: [locationHeader, countHeader])
		headerRow.orientation = .horizontal
		headerRow.distribution = .fill
		headerRow.alignment = .centerY
		headerRow.spacing = 8
		headerRow.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(headerRow)

		// The settings window gives every tab the same height. The extra space belongs to the list,
		// not to the header row, which would otherwise drift away from the list.
		headerRow.setHuggingPriority(.required, for: .vertical)
		descriptionLabel.setContentHuggingPriority(.required, for: .vertical)
		scrollView.setContentHuggingPriority(.defaultLow - 1, for: .vertical)

		NSLayoutConstraint.activate([
			headerRow.topAnchor.constraint(equalTo: descriptionLabel.bottomAnchor, constant: 6),
			headerRow.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
			headerRow.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
			scrollView.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 6)
		])
	}
	
	private lazy var directoryStore: AppDirectoryStore = {
		AppDirectoryStore(updateHandler: { [weak self] in
			self?.tableView.reloadData()
			self?.validateButtons()
		})
	}()
	
	
	// MARK: - Table
	
	func numberOfRows(in tableView: NSTableView) -> Int {
		directoryStore.URLs.count
	}

	func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
		guard let view = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("directoryCellView"), owner: self) as? AppDirectoryCellView else { return nil }
		view.url = directoryStore.URLs[row]
		
		return view
	}
	
	func tableViewSelectionDidChange(_ notification: Notification) {
		validateButtons()
	}
	
	
	// MARK: - Actions
	
	/// Possible actions on the segmented control.
	private enum Action: Int {
		/// Add a new directory to the list.
		case add = 0
		
		/// Remove the selected directory from the list.
		case delete = 1
	}
	
	@IBAction func performAction(_ sender: NSSegmentedControl) {
		switch Action(rawValue: sender.selectedSegment) {
		case .add:
			presentOpenPanel()
		case .delete:
			let selectedIndex = tableView.selectedRow
			guard selectedIndex != -1 else { return }
			let url = directoryStore.URLs[selectedIndex]
			if directoryStore.canRemove(url) {
				directoryStore.remove(url)
			}
		case .none:
			()
		}
	}
	
	private func validateButtons() {
		let selectedIndex = tableView.selectedRow
		let enabled = if selectedIndex == -1 {
			false
		} else {
			directoryStore.canRemove(directoryStore.URLs[selectedIndex])
		}
		
		actionControl.setEnabled(enabled, forSegment: Action.delete.rawValue)
	}
	
	private func presentOpenPanel() {
		guard let window = self.view.window else { return }
		let panel = NSOpenPanel()
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		
		panel.beginSheetModal(for: window) { response in
			guard response == .OK else { return }
			panel.urls.forEach { url in
				self.directoryStore.add(url)
			}
		}
	}
}
