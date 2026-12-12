import SwiftUI
import AppKit

extension EnvironmentValues {
    /// Space the floating glass overlays take at the top and bottom of the content, and at the trailing edge
    /// while the floating outline is shown.
    /// Scroll views inset their content by it so the first and last lines can scroll clear of the glass.
    @Entry public var overlayInsets = EdgeInsets()
}

extension NSScrollView {
    /// Applies overlay insets while keeping the automatic toolbar inset off (the representable already sits in the safe area).
    func applyOverlayInsets(_ e: EdgeInsets) {
        let wanted = NSEdgeInsets(top: e.top, left: 0, bottom: e.bottom, right: e.trailing)
        let cur = contentInsets
        guard cur.top != wanted.top || cur.bottom != wanted.bottom || cur.right != wanted.right || automaticallyAdjustsContentInsets else { return }
        automaticallyAdjustsContentInsets = false
        contentInsets = wanted
    }
}

extension NSScrollView {
    /// How far from the top of the clip view content is hidden: the content inset, or the toolbar when the scroll
    /// view runs under it, whichever is more.
    var coveredTop: CGFloat {
        let clip = contentView
        var top = clip.contentInsets.top
        if let window {
            let layout = clip.convert(window.contentLayoutRect, from: nil)
            let hidden = clip.isFlipped ? layout.minY - clip.bounds.minY : clip.bounds.maxY - layout.maxY
            top = max(top, hidden)
        }
        return top
    }
}
