import SwiftUI
import AppKit

/// Colour role of a piece of a tree row.
public enum RowRole: Sendable {
    case key, string, number, literal, comment, attribute, plain, secondary, tertiary
}

/// One piece of a row label. `field` marks where search hits of that field are drawn.
public struct RowRun {
    public var text: String
    public var role: RowRole
    public var field: SearchField?
    public var italic = false
    public var bold = false

    public init(_ text: String, _ role: RowRole, field: SearchField? = nil, italic: Bool = false, bold: Bool = false) {
        self.text = text
        self.role = role
        self.field = field
        self.italic = italic
        self.bold = bold
    }
}

/// Everything a tree row shows.
public struct RowContent {
    public var runs: [RowRun] = []
    public var hint = ""
    public var hintTip = ""
    /// The hint is a date: clicking it switches local/original time.
    public var hintIsDate = false
    public var hintAccent = false
    public var swatch: NSColor?
    public var thumbnail: URL?
    public var url: URL?
    public var canTable = false
    public var isTable = false
    public var typeName = ""
    public var copyTitle = String(localized: "Copy Value")
    public var pathGlyph = "$."
    public var pathText = ""

    public init() {}
}

/// A child slot in the outline: a node row or an inline table standing for some of the parent's children.
public enum OutlineChild: Hashable {
    case node(Int)
    case table(Int)
}

/// What the shared tree view needs from a format (JSON, XML, plist).
@MainActor
protocol OutlineModel: AnyObject, Observable {
    var shell: ShellState { get }
    var expanded: Set<Int> { get set }
    var selection: Set<Int> { get set }
    var focus: Int? { get set }
    var tables: Set<Int> { get set }
    var treeVersion: Int { get }
    /// Bumped when search matches change: rows redraw their highlights in place.
    var hitsVersion: Int { get }
    var expansionVersion: Int { get }
    var treeReveal: (node: Int, id: UUID)? { get }
    var filtering: Bool { get }

    var topLevel: [Int] { get }
    func parentOfNode(_ id: Int) -> Int?
    func outlineChildren(_ id: Int) -> [OutlineChild]
    func isExpandable(_ id: Int) -> Bool
    func rowContent(_ id: Int) -> RowContent
    func hits(for node: Int) -> [TreeHit]
    var currentHit: TreeHit? { get }

    func setExpanded(_ id: Int, _ open: Bool)
    func toggleTable(_ id: Int)
    func copyValue(_ id: Int)
    func copyPath(_ id: Int)
    func copySelectionToPasteboard()
    /// Space on a row with local media: preview it. Returns false when there is nothing to preview.
    func previewMedia(_ id: Int) -> Bool

    /// Inline table for the given container.
    func tableColumns(_ id: Int) -> [String]
    func tableRows(_ id: Int) -> [(id: Int, label: String)]
    func tableCell(row: Int, column: String) -> TableCellContent?
    func openInspectorForCell(_ id: Int) -> Bool
}

/// One table cell.
public struct TableCellContent {
    public var node: Int
    public var text: String
    public var role: RowRole
    public var help: String
    public var thumbnail: URL?

    public init(node: Int, text: String, role: RowRole, help: String, thumbnail: URL? = nil) {
        self.node = node
        self.text = text
        self.role = role
        self.help = help
        self.thumbnail = thumbnail
    }
}

extension RowRole {
    var nsColor: NSColor {
        switch self {
        case .key: Palette.key
        case .string: Palette.string
        case .number: Palette.number
        case .literal: Palette.literal
        case .comment: Palette.comment
        case .attribute: Palette.literal
        case .plain: .labelColor
        case .secondary: .secondaryLabelColor
        case .tertiary: .tertiaryLabelColor
        }
    }

    var color: Color { Color(nsColor: nsColor) }
}

extension OutlineModel {
    /// Node ids of the visible tree rows in order (tables count as their parent's children being hidden).
    func visibleRows() -> [Int] {
        var out: [Int] = []
        func walk(_ ids: [OutlineChild]) {
            for c in ids {
                guard case .node(let id) = c else { continue }
                out.append(id)
                if expanded.contains(id) || filtering { walk(outlineChildren(id)) }
            }
        }
        walk(topLevel.map { .node($0) })
        return out
    }
}

extension OutlineModel {
    /// What Expand All opens: folded rows level by level, up to `budget` new rows. A small file opens fully; a huge one
    /// opens in steps, more with each press, since opening millions of rows at once froze the window for many seconds.
    func expandAllStep(budget: Int = 50_000) -> Set<Int> {
        var result = expanded
        var added = 0
        var queue = topLevel
        var i = 0
        while i < queue.count {
            let id = queue[i]
            i += 1
            guard isExpandable(id) else { continue }
            let kids = outlineChildren(id).compactMap { child -> Int? in
                if case .node(let k) = child { return k }
                return nil
            }
            if !result.contains(id) {
                if added > 0 && added + kids.count > budget { break }
                result.insert(id)
                added += kids.count
            }
            queue.append(contentsOf: kids)
        }
        return result
    }
}
