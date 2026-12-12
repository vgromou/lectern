import SwiftUI
import AppKit

/// A short message shown at the bottom of the window ("Path copied"), or a HUD.
public struct Toast: Equatable {
    public var text: String
    public var id = UUID()
}

/// State shared by every reader window regardless of format: file, edit buffer,
/// view mode, sidebar, inspector, search, zoom and transient messages.
@Observable @MainActor
public final class ShellState {
    public let family: DocumentFamily
    public var fileURL: URL?
    public var fileName: String
    public let buffer: EditBuffer

    public var contentMode: ContentMode = .structured
    public var sidebarMode: SidebarMode = .structure
    public var sidebarVisibility: NavigationSplitViewVisibility = .all
    public var inspectorShown = false

    // Search
    public var query = "" {
        didSet {
            if query != oldValue { searchChanged?() }
            let active = hasQuery
            if searchActive != active { searchActive = active }
        }
    }

    /// Whether a search runs (`hasQuery`), kept as its own value so that views showing only that do not update on
    /// every keystroke.
    public private(set) var searchActive = false
    /// Set to put the focus in the search field; the window clears it once done.
    public var searchPresented = false
    public var searchScope: SearchScope = .all {
        didSet { if searchScope != oldValue { searchChanged?() } }
    }
    /// Called when the query or its scope changes (set by the window's controller). A call, not a view watching
    /// the query, so typing does not lay the window out.
    @ObservationIgnored public var searchChanged: (() -> Void)?
    public var filterOnly = false
    /// 0-based index of the current match, and number of matches (set by the format).
    public var matchIndex = 0
    public var matchCount = 0
    /// Replaces the match counter (path queries: "Return to go", "No such path").
    public var searchNote: String?

    public var dateMode: DateDisplayMode = .local
    public var fontSize: CGFloat = Preferences.defaultFontSize
    /// The floating structure outline at the right edge (JSON and XML; Markdown keeps its own setting).
    public var floatingOutline = UserDefaults.standard.object(forKey: Preferences.floatingOutlineKey) as? Bool ?? true
    public var toast: Toast?
    public var folderFiles: [FolderFile] = []
    /// True in a Quick Look preview: nothing is remembered per file and there is no sidebar or editor.
    public var isPreview = false
    /// Opens another document in Lectern (links to Markdown files).
    @ObservationIgnored public var openDocument: ((URL) -> Void)?
    /// The window showing this document.
    @ObservationIgnored public weak var window: NSWindow?
    /// Frame taken over from the window this one replaces (Files in Folder).
    @ObservationIgnored var handoffFrame: NSRect?

    /// Index of the error shown in the error capsule.
    public var issueIndex = 0
    /// Ask the visible text view (or editor) to reveal a UTF-16 location; set and observed.
    public var reveal: RevealRequest?

    /// How long the last parse took, shown in the subtitle.
    public var parseSeconds: TimeInterval = 0

    /// When the window's state was created, for the "first paint" log.
    @ObservationIgnored public let createdAt = ProcessInfo.processInfo.systemUptime

    public init(family: DocumentFamily, fileURL: URL?, text: String) {
        self.family = family
        self.fileURL = fileURL
        self.fileName = fileURL?.lastPathComponent ?? String(localized: "Untitled")
        self.buffer = EditBuffer(text: text)
        if let size = UserDefaults.standard.object(forKey: Preferences.editorFontSizeKey) as? Double {
            fontSize = CGFloat(size)
        }
        if let raw = UserDefaults.standard.string(forKey: Preferences.defaultDateModeKey), let m = DateDisplayMode(rawValue: raw) {
            dateMode = m
        }
        if let h = WindowHandoff.take(fileURL) {
            sidebarMode = h.sidebarMode
            sidebarVisibility = h.sidebarVisibility
            inspectorShown = h.inspectorShown
            handoffFrame = h.frame
        }
    }

    /// Called when the reader view lands in its window.
    func attach(to window: NSWindow) {
        self.window = window
        if let frame = handoffFrame {
            handoffFrame = nil
            window.setFrame(frame, display: true)
            // It takes the place of the window it replaces: no zoom-in as for a new window.
            let behavior = window.animationBehavior
            window.animationBehavior = .none
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { window.animationBehavior = behavior }
        }
    }

    public var isEditing: Bool { buffer.isEditing }
    public var isDirty: Bool { buffer.isDirty }
    public var hasQuery: Bool { query.trimmingCharacters(in: .whitespaces).count >= 2 }

    public func show(_ text: String) {
        withAnimation(.snappy) { toast = Toast(text: text) }
        let id = toast?.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if self.toast?.id == id { withAnimation(.snappy) { self.toast = nil } }
        }
    }

    public func copy(_ string: String, toast message: String? = nil) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(string, forType: .string)
        show(message ?? String(localized: "Copied"))
    }

    public func zoom(_ delta: CGFloat?) {
        if let delta {
            fontSize = min(Preferences.maxFontSize, max(Preferences.minFontSize, fontSize + delta))
        } else {
            fontSize = Preferences.defaultFontSize
        }
        UserDefaults.standard.set(Double(fontSize), forKey: Preferences.editorFontSizeKey)
    }

    public var canZoomIn: Bool { fontSize < Preferences.maxFontSize }
    public var canZoomOut: Bool { fontSize > Preferences.minFontSize }
    public var isActualSize: Bool { fontSize == Preferences.defaultFontSize }

    public func requestReveal(utf16 location: Int, length: Int = 0, select: Bool = false, atTop: Bool = false) {
        reveal = RevealRequest(location: location, length: length, select: select, atTop: atTop)
    }
}

/// A request to scroll a text view to a range (and optionally select it).
public struct RevealRequest: Equatable {
    public var location: Int
    public var length: Int
    public var select: Bool
    /// Scroll so the range starts at the top of the view (table of contents) instead of just into view.
    public var atTop = false
    public var id = UUID()
}

extension Preferences {
    public static let defaultFontSize: CGFloat = 13
    static let floatingOutlineKey = "floatingOutline"
    public static let minFontSize: CGFloat = 9
    public static let maxFontSize: CGFloat = 28
}
