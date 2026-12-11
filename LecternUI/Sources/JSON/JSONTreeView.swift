import SwiftUI
import AppKit

/// The JSON tree: an NSOutlineView with lazy rows, Finder-like keyboard and multi-selection,
/// hover actions, value hints and inline tables for arrays of objects.
struct JSONTreeView: NSViewRepresentable {
    let model: JSONFormat

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = JSONOutlineView()
        outline.coordinator = context.coordinator
        let column = NSTableColumn(identifier: .init("node"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .inset
        outline.rowSizeStyle = .custom
        outline.allowsMultipleSelection = true
        outline.allowsEmptySelection = true
        outline.usesAutomaticRowHeights = false
        outline.indentationPerLevel = 18
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.backgroundColor = .clear
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(Coordinator.doubleClicked(_:))
        outline.setAccessibilityLabel(String(localized: "JSON tree"))

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.applyOverlayInsets(context.environment.overlayInsets)
        context.coordinator.outline = outline
        context.coordinator.reload()
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        nsView.applyOverlayInsets(context.environment.overlayInsets)
        let c = context.coordinator
        // Read observed state so SwiftUI calls us when it changes.
        let signature = "\(model.treeVersion)|\(model.shell.dateMode)|\(model.shell.fontSize)|\(model.shell.matchIndex)|\(model.sortKeys)"
        let expansion = model.expansionVersion
        let reveal = model.treeReveal
        let selection = model.selection
        if signature != c.signature {
            c.signature = signature
            c.reload()
        } else if expansion != c.expansionVersion {
            c.syncExpansion()
        }
        c.expansionVersion = expansion
        c.syncSelection(selection)
        if let reveal, reveal.id != c.lastReveal {
            c.lastReveal = reveal.id
            c.reveal(reveal.node)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        let model: JSONFormat
        weak var outline: JSONOutlineView?
        var signature = ""
        var expansionVersion = -1
        var lastReveal: UUID?
        private var syncing = false
        private var items: [Int: NodeItem] = [:]
        private var thumbs: [String: NSImage] = [:]

        init(model: JSONFormat) { self.model = model }

        func item(_ id: Int, table: Bool = false) -> NodeItem {
            let key = table ? -id - 1 : id
            if let i = items[key] { return i }
            let i = NodeItem(id: id, isTable: table)
            items[key] = i
            return i
        }

        func reload() {
            guard let outline else { return }
            syncing = true
            items.removeAll()
            outline.reloadData()
            applyExpansion(nil)
            syncing = false
            syncSelection(model.selection, force: true)
        }

        func syncExpansion() {
            syncing = true
            applyExpansion(nil)
            syncing = false
        }

        private func applyExpansion(_ parent: NodeItem?) {
            guard let outline else { return }
            let count = outlineView(outline, numberOfChildrenOfItem: parent)
            for i in 0..<count {
                guard let it = outlineView(outline, child: i, ofItem: parent) as? NodeItem, !it.isTable else { continue }
                guard outlineView(outline, isItemExpandable: it) else { continue }
                let want = model.expanded.contains(it.id) || (model.shell.filterOnly && model.shell.hasQuery)
                if want {
                    if !outline.isItemExpanded(it) { outline.expandItem(it) }
                    applyExpansion(it)
                } else if outline.isItemExpanded(it) {
                    outline.collapseItem(it)
                }
            }
        }

        func syncSelection(_ ids: Set<Int>, force: Bool = false) {
            guard let outline else { return }
            let current = Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? NodeItem)?.id })
            guard force || current != ids else { return }
            var rows = IndexSet()
            for id in ids {
                let r = outline.row(forItem: item(id))
                if r >= 0 { rows.insert(r) }
            }
            syncing = true
            outline.selectRowIndexes(rows, byExtendingSelection: false)
            syncing = false
        }

        func reveal(_ id: Int) {
            guard let outline else { return }
            syncExpansion()
            let r = outline.row(forItem: item(id))
            guard r >= 0 else { return }
            syncing = true
            if !outline.selectedRowIndexes.contains(r) { outline.selectRowIndexes([r], byExtendingSelection: false) }
            syncing = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.allowsImplicitAnimation = true
                outline.scrollRowToVisible(r)
            }
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let outline, let it = outline.item(atRow: outline.clickedRow) as? NodeItem, !it.isTable else { return }
            if outline.isItemExpanded(it) { outline.collapseItem(it) } else { outline.expandItem(it) }
        }

        // MARK: Data source

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let it = item as? NodeItem else { return model.topLevel.count }
            if it.isTable { return 0 }
            if model.tables.contains(it.id) && !(model.shell.filterOnly && model.shell.hasQuery) { return 1 }
            return model.children(it.id).count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let it = item as? NodeItem else { return self.item(model.topLevel[index]) }
            if model.tables.contains(it.id) && !(model.shell.filterOnly && model.shell.hasQuery) { return self.item(it.id, table: true) }
            return self.item(model.children(it.id)[index])
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let it = item as? NodeItem, !it.isTable, let doc = model.doc else { return false }
            return doc.isContainer(it.id) && doc.childCount(it.id) > 0
        }

        // MARK: Delegate

        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            let base = max(20, ceil(model.shell.fontSize * 1.75))
            guard let it = item as? NodeItem, it.isTable, let doc = model.doc else { return base }
            let rows = min(doc.childCount(it.id), 12)
            return CGFloat(rows + 1) * 24 + 14
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            HoverRowView()
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let it = item as? NodeItem else { return nil }
            if it.isTable {
                let host = NSHostingView(rootView: JSONTableView(model: model, arrayID: it.id).padding(.vertical, 6).padding(.trailing, 12))
                return host
            }
            let cell = (outlineView.makeView(withIdentifier: JSONRowCell.reuseID, owner: nil) as? JSONRowCell) ?? JSONRowCell()
            cell.configure(model: model, id: it.id, coordinator: self)
            return cell
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            !((item as? NodeItem)?.isTable ?? false)
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let outline else { return }
            let ids = Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? NodeItem)?.id })
            model.selection = ids
            if let r = outline.selectedRowIndexes.last, let it = outline.item(atRow: outline.clickedRow >= 0 ? outline.clickedRow : r) as? NodeItem {
                model.focus = it.id
            } else if ids.isEmpty {
                model.focus = nil
            }
        }

        func outlineViewItemDidExpand(_ notification: Notification) {
            guard !syncing, let it = notification.userInfo?["NSObject"] as? NodeItem else { return }
            model.setExpanded(it.id, true)
            expansionVersion = model.expansionVersion
            if let cell = cellView(for: it) { cell.configure(model: model, id: it.id, coordinator: self) }
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard !syncing, let it = notification.userInfo?["NSObject"] as? NodeItem else { return }
            model.setExpanded(it.id, false)
            expansionVersion = model.expansionVersion
            if let cell = cellView(for: it) { cell.configure(model: model, id: it.id, coordinator: self) }
        }

        private func cellView(for item: NodeItem) -> JSONRowCell? {
            guard let outline else { return nil }
            let r = outline.row(forItem: item)
            return r >= 0 ? outline.view(atColumn: 0, row: r, makeIfNecessary: false) as? JSONRowCell : nil
        }

        func thumbnail(_ url: URL) -> NSImage? {
            if let t = thumbs[url.path] { return t }
            guard let img = NSImage(contentsOf: url) else { return nil }
            thumbs[url.path] = img
            return img
        }

        func copySelection() { model.perform(.copySelection) }
    }
}

final class NodeItem: NSObject {
    let id: Int
    let isTable: Bool
    init(id: Int, isTable: Bool) {
        self.id = id
        self.isTable = isTable
    }
}

/// Outline view that copies the selection on ⌘C and opens Quick Look-like previews on Space.
final class JSONOutlineView: NSOutlineView {
    weak var coordinator: JSONTreeView.Coordinator?

    @objc func copy(_ sender: Any?) { coordinator?.copySelection() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return selectedRowIndexes.count > 0 }
        return super.validateUserInterfaceItem(item)
    }

    override func keyDown(with event: NSEvent) {
        // Space: preview a local image or video, otherwise show or hide the inspector.
        if event.charactersIgnoringModifiers == " ", let c = coordinator {
            if let id = c.model.focus, c.model.previewMedia(id) { return }
            c.model.shell.inspectorShown.toggle()
            return
        }
        super.keyDown(with: event)
    }
}

/// Row view that tells its cell when the mouse is over it.
final class HoverRowView: NSTableRowView {
    private var area: NSTrackingArea?
    var isHovered = false {
        didSet { updateCell() }
    }

    override var isSelected: Bool {
        didSet { updateCell() }
    }

    // viewAtColumn: asserts while the row has no cells yet, so look at subviews.
    private func updateCell() {
        for case let cell as JSONRowCell in subviews { cell.setHover(isHovered || isSelected) }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? JSONRowCell)?.setHover(isHovered || isSelected)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
}
