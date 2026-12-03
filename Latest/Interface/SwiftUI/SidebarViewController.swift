//
//  SidebarViewController.swift
//  Latest
//

import AppKit
import SwiftUI

/// Hosts the SwiftUI app list in the split view's sidebar.
class SidebarViewController: NSViewController {
	func show(_ model: AppListModel) {
		let host = NSHostingView(rootView: SidebarView(model: model))
		host.sizingOptions = []
		host.translatesAutoresizingMaskIntoConstraints = false
		self.view.addSubview(host)
		NSLayoutConstraint.activate([
			host.topAnchor.constraint(equalTo: self.view.topAnchor),
			host.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
			host.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
			host.trailingAnchor.constraint(equalTo: self.view.trailingAnchor)
		])
	}
}
