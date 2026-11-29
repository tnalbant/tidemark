//
//  SettingsTabViewController.swift
//  Latest
//
//  Created by Max Langer on 27.12.24.
//  Copyright © 2024 Max Langer. All rights reserved.
//

import AppKit

/// Base view controller for settings views.
class SettingsTabItemViewController: NSViewController {
	
	@IBOutlet weak var animatingTrailingConstraint: NSLayoutConstraint!
	@IBOutlet weak var animatingBottomConstraint: NSLayoutConstraint!
	
	/// Asks the controller to prepare its contents for animation.
	///
	/// This controller deactivates two constraints which allow the window frame to be animated.
	func prepareForAnimation() {
		animatingTrailingConstraint.priority = .init(10)
		animatingBottomConstraint.priority = .init(10)
	}
	
	/// Asks the controller to revert any changes to its contents done for animating.
	///
	/// This controller deactivates two constraints which allow the window frame to be animated.
	func commitAnimation() {
		animatingTrailingConstraint.priority = .required
		animatingBottomConstraint.priority = .required
	}
}

/// Tab bar controller handling animation transitions between tab items.
class SettingsTabViewController: NSTabViewController {
	
	// MARK: - View Lifecycle
	
	override func viewDidLoad() {
		super.viewDidLoad()

		let automationItem = NSTabViewItem(viewController: AutomationSettingsViewController())
		automationItem.label = NSLocalizedString("AutomationSettingsTab", value: "Automation", comment: "Settings tab title for background checks and the menu bar item.")
		automationItem.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
		insertTabViewItem(automationItem, at: 1)
		tabView.tabViewBorderType = .none
		tabView.controlSize = .regular
		NSLayoutConstraint.activate([
			tabView.widthAnchor.constraint(greaterThanOrEqualToConstant: 440),
			tabView.heightAnchor.constraint(greaterThanOrEqualToConstant: 400)
		])
	}

	override func viewWillAppear() {
		super.viewWillAppear()
		view.window?.toolbarStyle = .preference
		prepareForPresentation(of: tabView.selectedTabViewItem)
	}
	
	override func viewDidAppear() {
		super.viewDidAppear()
		commitPresentation(of: tabView.selectedTabViewItem, animated: false)
	}

	// MARK: - Tab View
	
    override func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, willSelect: tabViewItem)
		prepareForPresentation(of: tabViewItem)
    }

	override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
		super.tabView(tabView, didSelect: tabViewItem)
		commitPresentation(of: tabViewItem, animated: true)
	}
	
	// MARK: - Animation
	
	private func prepareForPresentation(of tabViewItem: NSTabViewItem?) {
		(tabViewItem?.viewController as? SettingsTabItemViewController)?.prepareForAnimation()
	}
	
	private func commitPresentation(of tabViewItem: NSTabViewItem?, animated: Bool) {
		if let tabViewItem = tabViewItem {
			view.window?.title = tabViewItem.label
			resizeWindowToFit(tabViewItem: tabViewItem, animated: animated)
		}
	}
	
	/// Applies the same content size to the tab controller and its host window.
	func applySharedContentSize() {
		view.window?.setContentSize(NSSize(width: 440, height: 400))
	}

    /// Resizes the window to the shared settings content size.
	private func resizeWindowToFit(tabViewItem: NSTabViewItem, animated: Bool) {
        guard view.window != nil else {
            return
        }

		applySharedContentSize()
		let newFrame = view.window?.frame ?? .zero
		
		if animated {
			NSAnimationContext.runAnimationGroup { context in
				context.duration = view.window?.animationResizeTime(newFrame) ?? 0
			} completionHandler: {
				(tabViewItem.viewController as? SettingsTabItemViewController)?.commitAnimation()
			}
		} else {
			(tabViewItem.viewController as? SettingsTabItemViewController)?.commitAnimation()
		}
    }
}
