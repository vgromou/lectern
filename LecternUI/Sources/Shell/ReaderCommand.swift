import SwiftUI

public enum SidebarMode: String, Sendable, CaseIterable {
    /// Structure (JSON, XML) or Contents (Markdown).
    case structure
    case files
    case results
}

/// Main content mode: the tree (or rendered Markdown) or the text.
public enum ContentMode: String, Sendable, CaseIterable {
    case structured, text
}

/// Everything the menus, toolbar and shortcuts can ask a reader window to do.
public enum ReaderCommand: Hashable, Sendable {
    case save, saveAs, revert
    case toggleEdit, finishEditing
    case copySelection, copyPath, copyWhole, copyWholeMinified, copyAsInFile, copyPlistAsJSON
    case copyMarkdown, copyPlainText, copyRichText
    case selectAll
    case find, findNext, findPrevious, goToPath
    case contentMode(ContentMode)
    case expandAll, collapseAll
    case dateMode(DateDisplayMode)
    case toggleSortKeys, toggleRawText, toggleComments
    case zoomIn, zoomOut, zoomReset
    case toggleFloatingTOC
    case columnWidth(wide: Bool)
    case toggleSidebar, toggleInspector
    case sidebarMode(SidebarMode)
    case openFile(URL)
    case openFileInNewWindow(URL)
    case showFilesInSidebar
    case undoEdits
    case fix
}

/// State the menus need to draw themselves (titles, checkmarks, enabled flags).
public struct CommandState: Equatable {
    public var family: DocumentFamily = .json
    public var isEditing = false
    public var isDirty = false
    public var isBroken = false
    public var canFix = false
    public var contentMode: ContentMode = .structured
    public var structuredAvailable = true
    public var dateMode: DateDisplayMode = .local
    public var hasDates = false
    public var sortKeys = false
    public var rawText = false
    public var rawTextAvailable = true
    public var showComments = true
    public var isPlist = false
    public var selectionCount = 0
    public var sidebarVisible = true
    public var inspectorVisible = false
    public var inspectorAvailable = true
    public var sidebarMode: SidebarMode = .structure
    public var folderName: String?
    public var folderFiles: [URL] = []
    public var currentFile: URL?
    public var hasSearch = false
    public var canExpandAll = false
    public var canCollapseAll = false
    public var canZoomIn = true
    public var canZoomOut = true
    public var isActualSize = true
    public var floatingTOC = true
    public var wideColumn = false

    public init() {}
}

/// A reader window that commands are sent to (the focused one).
@MainActor public protocol ReaderCommandTarget: AnyObject {
    var commandState: CommandState { get }
    func perform(_ command: ReaderCommand)
}

/// Boxes the focused target so it can be published as a focused scene value.
public struct ReaderTargetBox: Equatable {
    public let target: any ReaderCommandTarget
    public static func == (a: ReaderTargetBox, b: ReaderTargetBox) -> Bool { a.target === b.target }
}

extension FocusedValues {
    @Entry public var readerTarget: ReaderTargetBox?
}
