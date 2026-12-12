import SwiftUI
import AppKit

/// The shared tree: an NSOutlineView with lazy rows, Finder-like keyboard and multi-selection,
/// hover actions, value hints and inline tables. JSON, XML and plist feed it through `OutlineModel`.
struct TreeOutlineView<Model: OutlineModel>: NSViewRepresentable {
    let model: Model
    var accessibilityLabel: String

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = TreeNSOutlineView()
        outline.handler = context.coordinator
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
        outline.setAccessibilityLabel(accessibilityLabel)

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
        // Hidden under the editor: catch up once editing ends instead of rebuilding at every pause in typing.
        if model.shell.isEditing { return }
        // Read observed state so SwiftUI calls us when it changes.
        // What the rows are (a change rebuilds the outline), and how they look (a change redraws the rows in place).
        // While only matches are shown, new matches change which rows there are.
        let signature = "\(model.treeVersion)|\(model.filtering)|\(model.filtering ? model.hitsVersion : 0)"
        let look = "\(model.shell.dateMode)|\(model.shell.fontSize)|\(model.shell.matchIndex)|\(model.hitsVersion)"
        let expansion = model.expansionVersion
        let reveal = model.treeReveal
        let selection = model.selection
        if signature != c.signature {
            // Dates switching between local and original time cross-fade instead of jumping.
            if c.dateMode != model.shell.dateMode, !c.signature.isEmpty, let layer = c.outline?.enclosingScrollView?.contentView.layer,
               !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.25
                layer.add(fade, forKey: "dates")
            }
            c.dateMode = model.shell.dateMode
            c.signature = signature
            c.look = look
            c.reload()
        } else {
            if look != c.look {
                if c.dateMode != model.shell.dateMode, let layer = c.outline?.enclosingScrollView?.contentView.layer,
                   !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = 0.25
                    layer.add(fade, forKey: "dates")
                }
                let heights = c.fontSize != model.shell.fontSize
                c.dateMode = model.shell.dateMode
                c.look = look
                c.refreshRows(heights: heights)
            }
            if expansion != c.expansionVersion { c.syncExpansion() }
        }
        c.fontSize = model.shell.fontSize
        c.expansionVersion = expansion
        c.syncSelection(selection)
        if let reveal, reveal.id != c.lastReveal {
            c.lastReveal = reveal.id
            c.reveal(reveal.node)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, TreeOutlineHandler {
        let model: Model
        weak var outline: TreeNSOutlineView?
        var signature = ""
        var look = ""
        var fontSize: CGFloat = 0
        var dateMode: DateDisplayMode?
        var expansionVersion = -1
        var lastReveal: UUID?
        private var syncing = false
        private var items: [OutlineChild: NodeItem] = [:]
        private var thumbs: [String: NSImage] = [:]
        /// Children per node for this pass: NSOutlineView asks for them one index at a time.
        private var childCache: [Int: [OutlineChild]] = [:]
        private var topCache: [Int]?
        /// Nodes the outline has expanded at some point (a superset of the open ones).
        private var opened = Set<Int>()

        private func children(_ id: Int) -> [OutlineChild] {
            if let c = childCache[id] { return c }
            let c = model.outlineChildren(id)
            childCache[id] = c
            return c
        }

        private var topLevel: [Int] {
            if let t = topCache { return t }
            let t = model.topLevel
            topCache = t
            return t
        }

        private func clearChildCache() {
            childCache.removeAll(keepingCapacity: true)
            topCache = nil
        }

        init(model: Model) { self.model = model }

        func item(_ c: OutlineChild) -> NodeItem {
            if let i = items[c] { return i }
            let i = NodeItem(c)
            items[c] = i
            return i
        }

        func reload() {
            guard let outline else { return }
            syncing = true
            items.removeAll()
            opened.removeAll()
            clearChildCache()
            outline.reloadData()
            applyExpansion(nil)
            syncing = false
            syncSelection(model.selection, force: true)
            outline.updateHoverFromPointer()
        }

        /// Redraws the rows that exist with what they show now (dates, font size, current match), without rebuilding
        /// the outline: rebuilding made a date switch or a zoom step take over 100 ms even on a small file.
        func refreshRows(heights: Bool) {
            guard let outline else { return }
            if heights, outline.numberOfRows > 0 {
                NSAnimationContext.beginGrouping()
                NSAnimationContext.current.duration = 0
                outline.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<outline.numberOfRows))
                NSAnimationContext.endGrouping()
            }
            outline.enumerateAvailableRowViews { rowView, row in
                guard let cell = rowView.view(atColumn: 0) as? TreeRowCell,
                      let it = outline.item(atRow: row) as? NodeItem, let id = it.nodeID else { return }
                configure(cell, id)
            }
        }

        func syncExpansion() {
            // Closing many rows one by one is slow (Collapse All on a big file took most of a second): build the
            // outline again instead, which opens only what stays open.
            if opened.count > 500, opened.count - opened.intersection(model.expanded).count > 500 {
                reload()
                return
            }
            clearChildCache()
            syncing = true
            applyExpansion(nil)
            syncing = false
        }

        private func applyExpansion(_ parent: NodeItem?) {
            // One batch: opening rows one by one updated the visible rows each time.
            outline?.beginUpdates()
            applyExpansion(parent, expanded: model.expanded, filtering: model.filtering)
            outline?.endUpdates()
        }

        /// Opens the model's expanded nodes and closes the rest. Only nodes that are expanded in the model or
        /// were opened in the outline are looked at closely, so a node with 100 000 children stays cheap.
        private func applyExpansion(_ parent: NodeItem?, expanded: Set<Int>, filtering: Bool) {
            guard let outline else { return }
            let count = outlineView(outline, numberOfChildrenOfItem: parent)
            if count > 64, parent == nil || outline.isItemExpanded(parent),
               let last = outlineView(outline, child: count - 1, ofItem: parent) as? NodeItem {
                // Loads the outline's entries for all the children in one pass. Otherwise each expandItem below
                // searched the children from the start: 3 s to open 6 000 objects after leaving the editor.
                _ = outline.row(forItem: last)
            }
            for i in 0..<count {
                guard let it = outlineView(outline, child: i, ofItem: parent) as? NodeItem, let id = it.nodeID else { continue }
                if expanded.contains(id) || filtering {
                    guard model.isExpandable(id) else { continue }
                    if !outline.isItemExpanded(it) { outline.expandItem(it) }
                    applyExpansion(it, expanded: expanded, filtering: filtering)
                } else if opened.contains(id), outline.isItemExpanded(it) {
                    outline.collapseItem(it)
                }
            }
        }

        func syncSelection(_ ids: Set<Int>, force: Bool = false) {
            guard let outline else { return }
            let current = Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? NodeItem)?.nodeID })
            guard force || current != ids else { return }
            var rows = IndexSet()
            for id in ids {
                let r = outline.row(forItem: item(.node(id)))
                if r >= 0 { rows.insert(r) }
            }
            syncing = true
            outline.selectRowIndexes(rows, byExtendingSelection: false)
            syncing = false
        }

        func reveal(_ id: Int) {
            guard let outline else { return }
            syncExpansion()
            let r = outline.row(forItem: item(.node(id)))
            guard r >= 0 else { return }
            syncing = true
            if !outline.selectedRowIndexes.contains(r) { outline.selectRowIndexes([r], byExtendingSelection: false) }
            syncing = false
            scrollSmoothly(to: r)
        }

        /// Glides the row to the top of the visible area, clear of the toolbar, unless it is already in view.
        private func scrollSmoothly(to row: Int) {
            guard let outline, let scroll = outline.enclosingScrollView else { return }
            let clip = scroll.contentView
            let insets = clip.contentInsets
            let top = scroll.coveredTop
            let visible = clip.bounds
            let rowRect = outline.rect(ofRow: row)
            let shownTop = visible.minY + top
            let shownBottom = visible.maxY - insets.bottom
            guard rowRect.minY < shownTop || rowRect.maxY > shownBottom else { return }
            let maxY = max(-insets.top, outline.frame.height - clip.bounds.height + insets.bottom)
            let y = min(max(rowRect.minY - top - 8, -insets.top), maxY)
            let target = NSPoint(x: clip.bounds.minX, y: y)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                clip.scroll(to: target)
                scroll.reflectScrolledClipView(clip)
                return
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                clip.animator().setBoundsOrigin(target)
            } completionHandler: {
                MainActor.assumeIsolated { scroll.reflectScrolledClipView(clip) }
            }
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let outline, let it = outline.item(atRow: outline.clickedRow) as? NodeItem, it.nodeID != nil else { return }
            if outline.isItemExpanded(it) { outline.collapseItem(it) } else { outline.expandItem(it) }
        }

        // MARK: Data source

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let it = item as? NodeItem else { return topLevel.count }
            guard let id = it.nodeID else { return 0 }
            return children(id).count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let it = item as? NodeItem, let id = it.nodeID else { return self.item(.node(topLevel[index])) }
            return self.item(children(id)[index])
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let it = item as? NodeItem, let id = it.nodeID else { return false }
            return model.isExpandable(id)
        }

        // MARK: Delegate

        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            let base = max(20, ceil(model.shell.fontSize * 1.75))
            guard let it = item as? NodeItem, case .table(let id) = it.child else { return base }
            let rows = min(model.tableRows(id).count, 12)
            return CGFloat(rows + 1) * 24 + 14
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            HoverRowView()
        }

        func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
            guard let rowView = rowView as? HoverRowView, let outline = outlineView as? TreeNSOutlineView else { return }
            rowView.isHovered = row == outline.hoveredRow
        }

        func outlineView(_ outlineView: NSOutlineView, didRemove rowView: NSTableRowView, forRow row: Int) {
            (rowView as? HoverRowView)?.isHovered = false
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let it = item as? NodeItem else { return nil }
            if case .table(let id) = it.child {
                return NSHostingView(rootView: TreeTableView(model: model, containerID: id).padding(.vertical, 6).padding(.trailing, 12))
            }
            guard let id = it.nodeID else { return nil }
            let cell = (outlineView.makeView(withIdentifier: TreeRowCell.reuseID, owner: nil) as? TreeRowCell) ?? TreeRowCell()
            configure(cell, id)
            return cell
        }

        private func configure(_ cell: TreeRowCell, _ id: Int) {
            let content = model.rowContent(id)
            let thumb = content.thumbnail.flatMap(thumbnail)
            cell.configure(content: content, hits: model.hits(for: id), current: model.currentHit.flatMap { $0.node == id ? $0 : nil },
                           fontSize: model.shell.fontSize, thumbnail: thumb, actions: TreeRowActions(
                               toggleDates: { [weak self] in
                                   guard let s = self?.model.shell else { return }
                                   s.dateMode = s.dateMode == .local ? .original : .local
                               },
                               toggleTable: { [weak self] in self?.model.toggleTable(id) },
                               copyValue: { [weak self] in self?.model.copyValue(id) },
                               copyPath: { [weak self] in self?.model.copyPath(id) },
                               tableOn: model.tables.contains(id)))
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            (item as? NodeItem)?.nodeID != nil
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let outline else { return }
            let ids = Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? NodeItem)?.nodeID })
            model.selection = ids
            let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRowIndexes.last ?? -1
            if row >= 0, let id = (outline.item(atRow: row) as? NodeItem)?.nodeID, ids.contains(id) {
                model.focus = id
            } else if let last = outline.selectedRowIndexes.last, let id = (outline.item(atRow: last) as? NodeItem)?.nodeID {
                model.focus = id
            } else if ids.isEmpty {
                model.focus = nil
            }
        }

        func outlineViewItemDidExpand(_ notification: Notification) {
            itemChanged(notification, open: true)
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            itemChanged(notification, open: false)
        }

        private func itemChanged(_ notification: Notification, open: Bool) {
            if let id = (notification.userInfo?["NSObject"] as? NodeItem)?.nodeID {
                if open { opened.insert(id) } else { opened.remove(id) }
            }
            guard !syncing, let it = notification.userInfo?["NSObject"] as? NodeItem, let id = it.nodeID else { return }
            model.setExpanded(id, open)
            expansionVersion = model.expansionVersion
            if let outline {
                let r = outline.row(forItem: it)
                if r >= 0, let cell = outline.view(atColumn: 0, row: r, makeIfNecessary: false) as? TreeRowCell { configure(cell, id) }
            }
        }

        func thumbnail(_ url: URL) -> NSImage? {
            if let t = thumbs[url.path] { return t }
            guard let img = NSImage(contentsOf: url) else { return nil }
            thumbs[url.path] = img
            return img
        }

        // MARK: TreeOutlineHandler

        func copySelection() { model.copySelectionToPasteboard() }

        func spacePressed() {
            if let id = model.focus, model.previewMedia(id) { return }
            model.shell.inspectorShown.toggle()
        }
    }
}

@MainActor
protocol TreeOutlineHandler: AnyObject {
    func copySelection()
    func spacePressed()
}

final class NodeItem: NSObject {
    let child: OutlineChild
    init(_ child: OutlineChild) { self.child = child }
    var nodeID: Int? {
        if case .node(let id) = child { return id }
        return nil
    }
}

/// Outline view that copies the selection on ⌘C; Space previews media or toggles the inspector.
/// It also tracks the row under the pointer, while the mouse moves and while the content scrolls.
final class TreeNSOutlineView: NSOutlineView {
    weak var handler: TreeOutlineHandler?
    private var hoverArea: NSTrackingArea?
    private(set) var hoveredRow = -1
    private var clipObserver: NSObjectProtocol?

    isolated deinit {
        if let clipObserver { NotificationCenter.default.removeObserver(clipObserver) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(a)
        hoverArea = a
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let clipObserver { NotificationCenter.default.removeObserver(clipObserver) }
        clipObserver = nil
        guard let clip = enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        clipObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHoverFromPointer() }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHoveredRow(-1)
    }

    /// After scrolling or a reload the pointer may be over another row without having moved.
    func updateHoverFromPointer() {
        guard let window, window.isKeyWindow else { return setHoveredRow(-1) }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(p) else { return setHoveredRow(-1) }
        updateHover(at: p)
    }

    private func updateHover(at point: NSPoint) {
        setHoveredRow(visibleRect.contains(point) ? row(at: point) : -1)
    }

    private func setHoveredRow(_ row: Int) {
        guard row != hoveredRow else { return }
        if hoveredRow >= 0, hoveredRow < numberOfRows, let old = rowView(atRow: hoveredRow, makeIfNecessary: false) as? HoverRowView {
            old.isHovered = false
        }
        hoveredRow = row
        if row >= 0, let new = rowView(atRow: row, makeIfNecessary: false) as? HoverRowView {
            new.isHovered = true
        }
    }

    @objc func copy(_ sender: Any?) { handler?.copySelection() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return selectedRowIndexes.count > 0 }
        return super.validateUserInterfaceItem(item)
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " ", let handler {
            handler.spacePressed()
            return
        }
        super.keyDown(with: event)
    }
}

/// Row view that tells its cell when the mouse is over it or the row is selected.
/// The outline decides which row is hovered (see `TreeNSOutlineView.updateHover`), so a row that scrolls
/// out from under the pointer loses its buttons even though the mouse did not move.
final class HoverRowView: NSTableRowView {
    var isHovered = false {
        didSet { if isHovered != oldValue { updateCell() } }
    }

    override var isSelected: Bool {
        didSet { updateCell() }
    }

    // viewAtColumn: asserts while the row has no cells yet, so look at subviews.
    private func updateCell() {
        for case let cell as TreeRowCell in subviews { cell.setHover(isHovered || isSelected) }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? TreeRowCell)?.setHover(isHovered || isSelected)
    }

}

/// An inline table: one row per record, columns from the model; clicking a cell selects its node.
struct TreeTableView<Model: OutlineModel>: View {
    let model: Model
    let containerID: Int

    struct Row: Identifiable {
        let id: Int
        let label: String
    }

    struct Column: Identifiable, Hashable {
        let id: String
    }

    var body: some View {
        let rows = model.tableRows(containerID).map { Row(id: $0.id, label: $0.label) }
        let columns = model.tableColumns(containerID).map(Column.init)
        Table(rows, selection: Binding(get: { model.selection }, set: { model.selection = $0; model.focus = $0.first })) {
            TableColumn("#") { (r: Row) in
                Text(r.label).foregroundStyle(.secondary).monospacedDigit()
            }
            .width(min: 24, ideal: 32, max: 60)
            TableColumnForEach(columns) { col in
                TableColumn(col.id) { (r: Row) in
                    cell(row: r.id, column: col.id)
                }
                .width(min: 50, ideal: 120)
            }
        }
        .tableStyle(.bordered(alternatesRowBackgrounds: true))
        .font(.system(size: model.shell.fontSize - 1, design: .monospaced))
        .clipShape(.rect(cornerRadius: 8))
    }

    @ViewBuilder func cell(row: Int, column: String) -> some View {
        if let c = model.tableCell(row: row, column: column) {
            let hit = !model.hits(for: c.node).isEmpty
            Button {
                model.selection = [c.node]
                model.focus = c.node
                if model.openInspectorForCell(c.node) { model.shell.inspectorShown = true }
            } label: {
                HStack(spacing: 4) {
                    if let url = c.thumbnail, let img = NSImage(contentsOf: url) {
                        Image(nsImage: img).resizable().scaledToFit().frame(width: 16, height: 16).clipShape(.rect(cornerRadius: 2))
                    }
                    Text(c.text).foregroundStyle(hit ? Color.black : c.role.color).lineLimit(1)
                }
                .padding(.horizontal, hit ? 3 : 0)
                .background(hit ? Palette.color(model.currentHit?.node == c.node ? "SearchCurrent" : "SearchMatch") : .clear, in: .rect(cornerRadius: 3))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(c.help)
        } else {
            Text("").help(String(localized: "no value"))
        }
    }
}
