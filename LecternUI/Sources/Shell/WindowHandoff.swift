import SwiftUI
import AppKit

/// Opening another file from "Files in Folder" replaces the window, as in Preview: the new document's window
/// takes the old window's frame and sidebar, and the old window closes.
@MainActor enum WindowHandoff {
    struct State {
        var frame: NSRect
        var sidebarMode: SidebarMode
        var sidebarVisibility: NavigationSplitViewVisibility
        var inspectorShown: Bool
    }

    private static var pending: [URL: State] = [:]

    static func put(_ state: State, for url: URL) {
        pending[url.standardizedFileURL] = state
    }

    static func take(_ url: URL?) -> State? {
        guard let url else { return nil }
        return pending.removeValue(forKey: url.standardizedFileURL)
    }

    static func discard(_ url: URL) {
        pending.removeValue(forKey: url.standardizedFileURL)
    }
}

/// Reports the window a view is in (once it is in one).
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let v = ReaderView()
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}
