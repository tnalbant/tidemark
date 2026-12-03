//
//  DetailViewController.swift
//  Latest
//

import AppKit
import SwiftUI

/// Hosts the SwiftUI detail column.
class DetailViewController: NSViewController {
	func show(_ model: DetailModel) {
		let host = NSHostingView(rootView: DetailView(model: model))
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
