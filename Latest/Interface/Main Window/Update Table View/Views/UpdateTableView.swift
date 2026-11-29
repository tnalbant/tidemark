//
//  UpdateTableView.swift
//  Latest
//
//  Created by Max Langer on 16.08.18.
//  Copyright © 2018 Max Langer. All rights reserved.
//

import Cocoa

/// The tableView behind the updates list
class UpdateTableView: NSTableView {

    /// Only the separator lines for populated rows will be drawn
    override func drawGrid(inClipRect clipRect: NSRect) {}
 
    override func menu(for event: NSEvent) -> NSMenu? {
        let clickedPoint = self.convert(event.locationInWindow, from: nil)
        let row = self.row(at: clickedPoint)

        if row < 0 || self.delegate?.tableView!(self, isGroupRow: row) ?? false {
            return nil
        }
        
        return super.menu(for: event)
    }
    
}

/// A quiet, rounded selection treatment for application rows.
final class UpdateRowView: NSTableRowView {
	override func drawSelection(in dirtyRect: NSRect) {
		guard selectionHighlightStyle != .none else { return }

		let inset = NSInsetRect(dirtyRect, 8, 4)
		let path = NSBezierPath(roundedRect: inset, xRadius: Theme.Radius.row, yRadius: Theme.Radius.row)
		effectiveAppearance.performAsCurrentDrawingAppearance {
			Theme.Color.accentSoft.setFill()
			path.fill()
		}
	}
}
