import SwiftUI
import AppKit

extension EnvironmentValues {
    /// Space the floating glass overlays take at the top and bottom of the content.
    /// Scroll views inset their content by it so the first and last lines can scroll clear of the glass.
    @Entry public var overlayInsets = EdgeInsets()
}

extension NSScrollView {
    /// Applies overlay insets while keeping the automatic toolbar inset off (the representable already sits in the safe area).
    func applyOverlayInsets(_ e: EdgeInsets) {
        let wanted = NSEdgeInsets(top: e.top, left: 0, bottom: e.bottom, right: 0)
        let cur = contentInsets
        guard cur.top != wanted.top || cur.bottom != wanted.bottom || automaticallyAdjustsContentInsets else { return }
        automaticallyAdjustsContentInsets = false
        contentInsets = wanted
    }
}
