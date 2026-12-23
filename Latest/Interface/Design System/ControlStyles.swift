//
//  ControlStyles.swift
//  Latest
//

import SwiftUI

extension ShapeStyle where Self == Color {
	/// Secondary text. Unlike the system's secondary color it keeps 4.5:1 on the cards and in the sidebar.
	static var secondaryText: Color { Color(nsColor: Theme.Color.secondaryText) }
	/// Warnings, as text or symbol.
	static var warningText: Color { Color(nsColor: Theme.Color.warningText) }
}

/// The capsule all buttons of the app are made of.
///
/// A view has at most one main button, which is filled with the accent. All others are quiet.
/// Dialogs and alerts keep the buttons of the system.
struct CapsuleButtonStyle: ButtonStyle {
	enum Kind {
		/// The one main command of a view.
		case main
		/// Any other command next to a text or in a row.
		case quiet
		/// A quiet command that shares a line with the main button.
		case quietLarge
	}

	let kind: Kind
	/// Whether the button takes all the width it can get.
	var fillsWidth = false

	func makeBody(configuration: Configuration) -> some View {
		CapsuleBody(configuration: configuration, kind: self.kind, fillsWidth: self.fillsWidth)
	}

	private struct CapsuleBody: View {
		let configuration: Configuration
		let kind: Kind
		let fillsWidth: Bool
		@Environment(\.isEnabled) private var isEnabled

		var body: some View {
			let isLarge = self.kind != .quiet
			let isMain = self.kind == .main
			self.configuration.label
				.font(.system(size: isLarge ? 13 : 12, weight: .semibold))
				.lineLimit(1)
				.minimumScaleFactor(self.fillsWidth ? 0.75 : 1)
				.foregroundStyle(Color(nsColor: isMain ? Theme.Color.onAccent : Theme.Color.accentText))
				.padding(.horizontal, isLarge && !self.fillsWidth ? 22 : 12)
				.padding(.vertical, isLarge ? 8 : 5)
				.frame(maxWidth: self.fillsWidth ? .infinity : nil)
				.background(Color(nsColor: isMain ? Theme.Color.accent : Theme.Color.raisedSurface), in: .capsule)
				.contentShape(.capsule)
				.fixedSize(horizontal: !self.fillsWidth, vertical: true)
				.opacity(self.isEnabled ? (self.configuration.isPressed ? 0.75 : 1) : 0.45)
		}
	}
}

extension ButtonStyle where Self == CapsuleButtonStyle {
	static var main: CapsuleButtonStyle { CapsuleButtonStyle(kind: .main) }
	static var quiet: CapsuleButtonStyle { CapsuleButtonStyle(kind: .quiet) }
}
