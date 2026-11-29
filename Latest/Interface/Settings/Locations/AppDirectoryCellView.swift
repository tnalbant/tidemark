//
//  AppDirectoryCellView.swift
//  Latest
//
//  Created by Max Langer on 29.02.24.
//  Copyright © 2024 Max Langer. All rights reserved.
//

import Cocoa

/// View that holds a single location checked for updates.
class AppDirectoryCellView: NSTableCellView {
	
	/// The label holding the path of the directory.
	@IBOutlet private weak var titleLabel: NSTextField!
	
	/// The image view displaying the directories icon.
	@IBOutlet private weak var iconImageView: NSImageView!
	
	/// The label holding the app count for this directory.
	@IBOutlet private weak var appCountLabel: NSTextField!
	
	/// The activity indicator shown while the apps are being counted.
	@IBOutlet private weak var activityIndicator: NSProgressIndicator!
	
	/// The URL to be displayed by the cell.
	var url: URL? {
		didSet {
			guard url != oldValue else { return }
			
			isReachable = (try? url?.checkResourceIsReachable()) == true
			setUpView()
		}
	}
	
	var isReachable: Bool = false
	
	private var countRequestID = 0

	private func setUpView() {
		guard let url else {
			titleLabel.stringValue = ""
			iconImageView.image = nil
			appCountLabel.isHidden = true
			return
		}

		// Title
		titleLabel.stringValue = Self.displayName(for: url)
		titleLabel.toolTip = url.relativePath
		titleLabel.setAccessibilityLabel(titleLabel.stringValue)
		titleLabel.setAccessibilityHelp(url.relativePath)
		titleLabel.textColor = tintColor
		
		// Image
		iconImageView.image = icon
		
		// App Count
		countRequestID += 1
		let requestID = countRequestID
		activityIndicator.startAnimation(nil)
		appCountLabel.isHidden = true
		DispatchQueue.global().async {
			let count = BundleCollector.collectBundles(at: url).count
			DispatchQueue.main.async {
				guard requestID == self.countRequestID else { return }
				self.appCountLabel.isHidden = false
				self.activityIndicator.stopAnimation(nil)
				self.appCountLabel.stringValue = NumberFormatter.localizedString(from: NSNumber(value: count), number: .none)
				let format = NSLocalizedString("AppCountTooltip", value: "%d apps", comment: "Tooltip and accessibility value for the number of apps in a directory.")
				self.appCountLabel.toolTip = String.localizedStringWithFormat(format, count)
				self.appCountLabel.setAccessibilityLabel(self.appCountLabel.toolTip)
			}
		}
	}

	private static func displayName(for url: URL) -> String {
		let standardized = url.standardizedFileURL
		if standardized.path == "/Applications" {
			let format = NSLocalizedString("SystemApplicationsLocationWithPath", value: "System applications (%@)", comment: "User-friendly name and visible path for /Applications. The placeholder is the path.")
			return String.localizedStringWithFormat(format, "/Applications")
		}
		if let userApplications = FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask).first,
		   standardized == userApplications.standardizedFileURL {
			let format = NSLocalizedString("UserApplicationsLocationWithPath", value: "User applications (%@)", comment: "User-friendly name and visible path for ~/Applications. The placeholder is the path.")
			return String.localizedStringWithFormat(format, "~/Applications")
		}
		return url.lastPathComponent
	}
	
	private var tintColor: NSColor {
		isReachable ? .labelColor : .secondaryLabelColor
	}
	
	private var icon: NSImage {
		if isReachable {
			guard let url else { return NSImage() }
			return NSWorkspace.shared.icon(forFile: url.relativePath)
		}
		
		return NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "")!
	}
}
