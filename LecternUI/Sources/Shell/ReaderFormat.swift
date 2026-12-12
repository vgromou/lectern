import SwiftUI

/// One entry of the Copy ▾ menu.
public struct CopyMenuItem: Identifiable {
    public var id: String { title }
    public var title: String
    public var shortcut: KeyboardShortcut?
    public var isEnabled: Bool
    public var action: () -> Void
    /// Start a new section before this item.
    public var separatorBefore: Bool

    public init(_ title: String, shortcut: KeyboardShortcut? = nil, isEnabled: Bool = true, separatorBefore: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.shortcut = shortcut
        self.isEnabled = isEnabled
        self.separatorBefore = separatorBefore
        self.action = action
    }
}

/// What a format (JSON, XML, Markdown) plugs into the shared reader window.
@MainActor public protocol ReaderFormat: AnyObject, Observable {
    associatedtype StructuredView: View
    associatedtype TextContentView: View
    associatedtype OutlineView: View
    associatedtype ResultsView: View
    associatedtype InspectorView: View
    associatedtype StatusView: View

    var shell: ShellState { get }

    /// Parses the current text again (after open, edits, Fix, format change). Heavy work runs off the main actor.
    func reload(_ text: String) async

    /// The tree or rendered view can be shown (false for broken files).
    var structuredAvailable: Bool { get }
    /// Parse problems in the buffer text.
    var issues: [ParseIssue] { get }
    /// Fix is offered (JSON only, unambiguous problems).
    var canFix: Bool { get }
    /// Number of changes Fix would make.
    var fixCount: Int { get }
    /// Subtitle after the size: "128 keys", "1,204 words".
    var statsText: String { get }
    /// Collapse All / Expand All apply.
    var supportsFolding: Bool { get }
    /// The floating outline is over the content now (scroll views keep their rows clear of it).
    var floatingOutlineShown: Bool { get }
    /// Expand All would open something that is closed now.
    var canExpandAll: Bool { get }
    /// Collapse All would close something that is open now.
    var canCollapseAll: Bool { get }
    var inspectorAvailable: Bool { get }
    var outlineTitle: String { get }
    var searchPrompt: String { get }
    /// Tooltip of the main Copy button.
    var copyPrimaryTitle: String { get }
    func copyPrimary()
    func copyMenuItems() -> [CopyMenuItem]
    /// Extra buttons in the error capsule.
    var errorActions: [CopyMenuItem] { get }
    /// The document laid out one value per line, offered when the file has lines too long to edit. Nil when the
    /// format cannot do it without losing anything (comments, JSON Lines).
    func formattedForEditing() -> String?

    /// Highlighting and error marks for the editor, computed for the given text.
    func editorDecorations(for text: String, version: Int) -> SyntaxDecorations
    /// Runs the search for `shell.query` and updates `shell.matchCount`.
    func runSearch()
    /// Moves to the next (+1) or previous (−1) match.
    func stepMatch(_ delta: Int)
    /// Return pressed in the search field. Returns true when it was handled (a path query).
    func submitSearch() -> Bool

    /// Handles a command; returns false to let the shell handle it.
    func perform(_ command: ReaderCommand) -> Bool
    /// Fills format-specific menu state.
    func fill(_ state: inout CommandState)

    @ViewBuilder func structuredView() -> StructuredView
    @ViewBuilder func textView() -> TextContentView
    @ViewBuilder func outlineView() -> OutlineView
    @ViewBuilder func resultsView() -> ResultsView
    @ViewBuilder func inspectorView() -> InspectorView
    /// Bottom overlays: format/dialect menu, date switch, path bar.
    @ViewBuilder func statusView() -> StatusView
}

extension ReaderFormat {
    /// Extra buttons in the error capsule (JSON: "Open as JSONC").
    public var errorActions: [CopyMenuItem] { [] }
    public func formattedForEditing() -> String? { nil }
    public var floatingOutlineShown: Bool { false }
    public var canExpandAll: Bool { false }
    public var canCollapseAll: Bool { false }
}
