import SwiftUI
import AppKit
import QuickLook

/// Lectern XML: elements, attributes and property lists as a tree, folded text, tables and an inspector.
@Observable @MainActor
public final class XMLFormat: ReaderFormat, TreeSidebarModel {
    public let shell: ShellState

    public private(set) var tree: XMLTree? { didSet { fastTree = tree } }
    /// The same tree, read without observation tracking in per-row hot paths.
    @ObservationIgnored var fastTree: XMLTree?
    public private(set) var choice: XMLFormatChoice
    public private(set) var xmlPathFormat: XMLPathFormat
    public private(set) var plistPathFormat: XMLPathFormat
    public var showComments = true { didSet { treeVersion += 1 } }
    public var rawText = false
    public var expanded: Set<Int> = [] { didSet { expansionVersion += 1 } }
    public var selection: Set<Int> = []
    public var focus: Int?
    public var tables: Set<Int> = [] { didSet { treeVersion += 1 } }
    public private(set) var treeVersion = 0
    public private(set) var hitsVersion = 0
    public private(set) var expansionVersion = 0
    public var treeReveal: (node: Int, id: UUID)?
    public var previewURL: URL?

    public private(set) var hits: [TreeHit] = []
    private(set) var hitCounts: [Int: Int] = [:]
    private(set) var hitNodes: Set<Int> = []
    private(set) var filterKeep: Set<Int> = []
    private(set) var textMatches: [NSRange] = []

    public private(set) var hasDates = false
    /// Containers with children: what Expand All opens.
    private var foldableCount = 0
    private var analysisCache: [Int: ValueAnalysis] = [:]
    private var recordsCache: [Int: [Int]] = [:]
    private var cachedText: (key: String, model: XMLTextModel)?
    private var rawSyntax = SyntaxDecorations()
    var docVersion = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var searchGeneration = 0
    /// Documents with at least this many nodes are searched in the background.
    static let backgroundSearchNodes = 200_000
    @ObservationIgnored var structureCache: (key: String, entries: [StructureEntry])?
    private var loadedOnce = false
    /// Bumps on every reload; a parse that finishes after a newer one started is dropped.
    @ObservationIgnored private var reloadGeneration = 0
    /// Callers of a dropped reload wait here until the newest one has been applied.
    @ObservationIgnored private var reloadWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var appliedGeneration = 0

    public init(shell: ShellState) {
        self.shell = shell
        choice = FileMemory.value(shell.fileURL, "format", default: XMLFormatChoice.auto)
        xmlPathFormat = UserDefaults.standard.string(forKey: "xmlPathFormat").flatMap(XMLPathFormat.init(rawValue:)) ?? .xpath
        plistPathFormat = UserDefaults.standard.string(forKey: "plistPathFormat").flatMap(XMLPathFormat.init(rawValue:)) ?? .plistBuddy
        showComments = UserDefaults.standard.object(forKey: "xmlShowComments") as? Bool ?? true
    }

    public var isPlist: Bool { tree?.mode == .plist }
    public var pathFormat: XMLPathFormat { isPlist ? plistPathFormat : xmlPathFormat }

    // MARK: Loading

    public func reload(_ text: String) async {
        reloadGeneration += 1
        let generation = reloadGeneration
        let choice = self.choice
        let start = Date()
        let (newTree, tokens, dates, foldable) = await Task.detached(priority: .userInitiated) { () -> (XMLTree, [SyntaxToken], Bool, Int) in
            let bytes = Array(text.utf8)
            let t = XMLTree.parse(bytes: bytes, choice: choice)
            let tokens = t.isParsed && t.mode == .xml ? [] : XMLLexer.tokens(bytes: bytes)
            let foldable = t.isParsed ? XMLFormat.foldable(t).count : 0
            return (t, tokens, t.isParsed && XMLFormat.scanForDates(t), foldable)
        }.value
        guard generation == reloadGeneration else {
            if appliedGeneration != reloadGeneration {
                await withCheckedContinuation { reloadWaiters.append($0) }
            }
            return
        }
        defer {
            appliedGeneration = generation
            let waiters = reloadWaiters
            reloadWaiters = []
            for w in waiters { w.resume() }
        }
        shell.parseSeconds = Date().timeIntervalSince(start)
        perfMark("parsed", since: shell.createdAt)
        let oldCount = tree?.nodeCount
        let oldMode = tree?.mode
        tree = newTree
        hasDates = dates
        foldableCount = foldable
        analysisCache.removeAll()
        recordsCache.removeAll()
        cachedText = nil
        docVersion += 1
        rawSyntax = SyntaxDecorations(version: docVersion, tokens: tokens, issues: newTree.issues.textIssues(for: text))
        if !loadedOnce || oldCount != newTree.nodeCount || oldMode != newTree.mode {
            if newTree.isParsed { loadedOnce = true }
            resetState()
        } else {
            dropStaleIDs()
        }
        perfMark("reset state", since: shell.createdAt)
        treeVersion += 1
    }

    /// Keeps selection, folds and tables only for node ids the current tree has.
    private func dropStaleIDs() {
        let n = tree?.nodeCount ?? 0
        if let f = focus, f >= n { focus = nil }
        if selection.contains(where: { $0 >= n }) { selection = selection.filter { $0 < n } }
        if expanded.contains(where: { $0 >= n }) { expanded = expanded.filter { $0 < n } }
        if tables.contains(where: { $0 >= n }) { tables = tables.filter { $0 < n } }
    }

    /// Default folds and selection (port of `defaultExp` and `defaultSel`).
    private func resetState() {
        tables = []
        guard let tree, tree.isParsed else {
            expanded = []
            selection = []
            focus = nil
            return
        }
        let plist = tree.mode == .plist
        var e = Set<Int>()
        func walk(_ id: Int, _ depth: Int) {
            guard depth <= 4 else { return }
            let ek = elementKids(id).filter { k in
                plist ? !tree.children(k).isEmpty : tree.hasElementChildren(k)
            }
            var counts: [String: Int] = [:]
            for k in ek { counts[tree.name(k), default: 0] += 1 }
            var seen = Set<String>()
            for k in ek {
                let name = tree.name(k)
                let repeated = plist ? tree.plistType(id) == .array || (id == tree.root && tree.plistRootType == .array) : counts[name]! > 1
                if repeated && seen.contains(plist ? "" : name) { continue }
                seen.insert(plist ? "" : name)
                if plist && depth > 1 { continue }
                e.insert(k)
                walk(k, depth + 1)
            }
        }
        walk(tree.root, 0)
        expanded = e

        var found: Int?
        func find(_ id: Int) {
            guard found == nil else { return }
            if let r = records(id).first { found = r; return }
            for k in elementKids(id) { find(k) }
        }
        find(tree.root)
        let kids = tree.children(tree.root)
        let pick = found ?? kids.first { tree.node($0).kind == .element } ?? kids.first
        selection = pick.map { [$0] } ?? []
        focus = pick
    }

    nonisolated static func scanForDates(_ tree: XMLTree) -> Bool {
        var checked = 0
        for id in 0..<tree.nodeCount where checked < 20_000 {
            guard let a = analyze(tree, id) else { continue }
            checked += 1
            if a.date != nil { return true }
        }
        return false
    }

    /// Value analysis of a node with a value: attributes, simple elements, text and plist scalars.
    nonisolated static func analyze(_ tree: XMLTree, _ id: Int) -> ValueAnalysis? {
        let n = tree.node(id)
        guard let v = n.value, !n.isEmpty else { return nil }
        switch n.kind {
        case .attribute, .element:
            if let t = n.plistType {
                switch t {
                case .integer, .real: return ValueAnalyzer.analyze(number: v.trimmingCharacters(in: .whitespaces), key: n.name)
                case .string, .date: return ValueAnalyzer.analyze(string: v, key: n.name)
                default: return ValueAnalysis()
                }
            }
            return ValueAnalyzer.analyze(string: v, key: n.name)
        case .text, .cdata:
            return ValueAnalyzer.analyze(string: v, key: n.parent >= 0 ? tree.node(n.parent).name : nil)
        default:
            return nil
        }
    }

    // MARK: Structure

    public func analysis(_ id: Int) -> ValueAnalysis {
        if let a = analysisCache[id] { return a }
        guard let tree else { return ValueAnalysis() }
        let a = Self.analyze(tree, id) ?? ValueAnalysis()
        analysisCache[id] = a
        return a
    }

    func elementKids(_ id: Int) -> [Int] {
        guard let tree else { return [] }
        return tree.children(id).filter { tree.kind($0) == .element }
    }

    /// Repeated records under a node: plist arrays of dicts, or the most frequent child element (two or more).
    func records(_ id: Int) -> [Int] {
        if let r = recordsCache[id] { return r }
        guard let tree else { return [] }
        var out: [Int] = []
        let n = tree.node(id)
        let type = id == tree.root ? (tree.mode == .plist ? tree.plistRootType : nil) : n.plistType
        if tree.mode == .plist {
            if type == .array { out = tree.children(id).filter { tree.plistType($0) == .dict } }
        } else {
            let ek = elementKids(id)
            var counts: [String: Int] = [:]
            var order: [String] = []
            for k in ek {
                let name = tree.name(k)
                if counts[name] == nil { order.append(name) }
                counts[name, default: 0] += 1
            }
            if let top = order.max(by: { counts[$0]! < counts[$1]! || (counts[$0]! == counts[$1]! && order.firstIndex(of: $0)! > order.firstIndex(of: $1)!) }), counts[top]! >= 2 {
                out = ek.filter { tree.name($0) == top }
            }
        }
        recordsCache[id] = out
        return out
    }

    /// Two or more records, each with something inside: can be shown as a table.
    public func isTableable(_ id: Int) -> Bool {
        guard let tree else { return false }
        let r = records(id)
        return r.count >= 2 && r.allSatisfy { !tree.children($0).isEmpty }
    }

    /// Children in display order (comments hidden, search filter).
    public func children(_ id: Int) -> [Int] {
        guard let tree else { return [] }
        var k = tree.children(id)
        if !showComments && tree.mode == .xml { k = k.filter { tree.kind($0) != .comment } }
        if filtering { k = k.filter { filterKeep.contains($0) } }
        return k
    }

    public var topLevel: [Int] {
        guard let tree, tree.isParsed else { return [] }
        return children(tree.root)
    }

    public func pathString(_ id: Int) -> String {
        guard let tree, id >= 0, id < tree.nodeCount else { return "" }
        return pathFormat.format(tree.path(id))
    }

    public func localFile(_ path: String) -> URL? {
        guard let base = shell.fileURL?.deletingLastPathComponent(), !path.contains("://") else { return nil }
        let url = base.appendingPathComponent(path).standardizedFileURL
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Element children count ("3 elements") or plist container size.
    func countText(_ id: Int) -> String {
        guard let tree else { return "" }
        if tree.mode == .plist {
            let n = tree.children(id).count
            let type = id == tree.root ? tree.plistRootType : tree.node(id).plistType
            return type == .dict ? String(localized: "\(n) keys") : String(localized: "\(n) items")
        }
        return String(localized: "\(elementKids(id).count) elements")
    }

    /// Depth of nested elements under a node.
    func depthInside(_ id: Int) -> Int {
        let ek = elementKids(id)
        guard let tree, !ek.isEmpty else { return 0 }
        if tree.mode == .plist, !(tree.node(id).plistType?.isContainer ?? (id == tree.root)) { return 0 }
        return 1 + (ek.map { depthInside($0) }.max() ?? 0)
    }

    // MARK: Selection

    public func select(_ id: Int, reveal: Bool = true) {
        guard let tree, id < tree.nodeCount else { return }
        var e = expanded
        var p = tree.parent(id)
        while let x = p, x != tree.root { e.insert(x); p = tree.parent(x) }
        if e != expanded { expanded = e }
        selection = [id]
        focus = id
        if reveal {
            treeReveal = (id, UUID())
            if shell.contentMode == .text, let line = textModel()?.nodeLine[id], let m = cachedText?.model {
                let lines = UTF16Lines(m.text)
                shell.requestReveal(utf16: lines.starts[min(line, lines.starts.count - 1)], atTop: true)
            }
        }
    }

    public func toggle(_ id: Int, recursive: Bool) {
        guard let tree else { return }
        let open = !expanded.contains(id)
        if recursive {
            var e = expanded
            func walk(_ x: Int) {
                if tree.node(x).isContainer, !tree.children(x).isEmpty { if open { e.insert(x) } else { e.remove(x) } }
                for k in tree.children(x) { walk(k) }
            }
            walk(id)
            expanded = e
        } else if open {
            expanded.insert(id)
        } else {
            expanded.remove(id)
        }
    }

    func setExpanded(_ id: Int, _ open: Bool) {
        if open { if !expanded.contains(id) { expanded.insert(id) } } else if expanded.contains(id) { expanded.remove(id) }
    }

    // MARK: Text view

    func textModel() -> XMLTextModel? {
        guard let tree, tree.isParsed, tree.mode == .xml else { return nil }
        let key = "\(docVersion)|\(expansionVersion)|\(showComments)"
        if let c = cachedText, c.key == key { return c.model }
        let m = XMLTextModel.build(tree, expanded: expanded, hideComments: !showComments) { String(localized: "\($0) nodes") }
        cachedText = (key, m)
        return m
    }

    // MARK: Copy

    /// Containers and empty elements copy as XML; everything else copies its value.
    func copiesAsXML(_ id: Int) -> Bool {
        guard let tree else { return false }
        let n = tree.node(id)
        guard n.kind == .element else { return false }
        if let t = n.plistType { return t.isContainer }
        return n.value == nil
    }

    public func copyValue(_ id: Int) {
        guard let tree else { return }
        if copiesAsXML(id) {
            shell.copy(XMLSerializer.format(tree, node: id), toast: String(localized: "Element copied as XML"))
        } else {
            let n = tree.node(id)
            shell.copy(n.value ?? "", toast: n.kind == .attribute ? String(localized: "Attribute value copied") : String(localized: "Value copied"))
        }
    }

    public func copyPath(_ id: Int) {
        shell.copy(pathString(id), toast: String(localized: "Path copied"))
    }

    func copySelection() {
        guard let tree else { return }
        let ids = selection.sorted().filter { id in !selection.contains { $0 != id && tree.isAncestor($0, of: id) } }
        guard !ids.isEmpty else { return }
        if ids.count == 1 { copyValue(ids[0]); return }
        let text = ids.map { id -> String in
            let n = tree.node(id)
            switch n.kind {
            case .attribute: return n.name + "=\"" + XMLSerializer.escape(n.value ?? "", attribute: true) + "\""
            case .text: return XMLSerializer.escape(n.value ?? "")
            default: return XMLSerializer.format(tree, node: id)
            }
        }.joined(separator: "\n")
        shell.copy(text, toast: String(localized: "\(ids.count) nodes copied as XML"))
    }

    func copySelectedPaths() {
        let ids = selection.sorted()
        guard !ids.isEmpty else { return }
        shell.copy(ids.map(pathString).joined(separator: "\n"), toast: ids.count == 1 ? String(localized: "Path copied") : String(localized: "\(ids.count) paths copied"))
    }

    public func formattedForEditing() -> String? {
        guard let tree, tree.isParsed, !hasComments else { return nil }
        return XMLSerializer.format(tree, node: tree.root)
    }

    func copyMinified() {
        guard let tree, tree.isParsed else { return }
        shell.copy(XMLSerializer.format(tree, node: tree.root, minified: true), toast: String(localized: "Copied on one line"))
    }

    func copyAsInFile() {
        shell.copy(shell.buffer.text, toast: String(localized: "Copied as in file"))
    }

    func copyPlistJSON() {
        guard let tree, tree.isParsed, tree.mode == .plist else { return }
        shell.copy(XMLSerializer.plistJSON(tree, node: tree.root), toast: String(localized: "Property list copied as JSON"))
    }

    // MARK: ReaderFormat

    public var issues: [ParseIssue] { tree?.issues ?? [] }
    public var structuredAvailable: Bool { tree?.isParsed ?? false }
    public var canFix: Bool { false }
    public var fixCount: Int { 0 }
    public var statsText: String {
        guard let tree, tree.isParsed else { return "XML" }
        if tree.mode == .plist { return countText(tree.root) }
        return String(localized: "\(tree.elementCount) elements")
    }
    public var supportsFolding: Bool { true }
    public var inspectorAvailable: Bool { structuredAvailable }
    public var outlineTitle: String { String(localized: "Structure") }
    public var searchPrompt: String { isPlist ? String(localized: "Key, value or :path") : String(localized: "Name, value or /path") }
    public var copyPrimaryTitle: String { isPlist ? String(localized: "Copy Property List") : String(localized: "Copy XML") }
    var hasComments: Bool { shell.buffer.text.contains("<!--") }

    public func copyPrimary() {
        guard let tree, tree.isParsed else { shell.copy(shell.buffer.text); return }
        shell.copy(XMLSerializer.format(tree, node: tree.root), toast: isPlist ? String(localized: "Property list copied") : String(localized: "XML copied"))
    }

    public func copyMenuItems() -> [CopyMenuItem] {
        let ok = structuredAvailable
        var items = [
            CopyMenuItem(copyPrimaryTitle, isEnabled: ok) { [weak self] in self?.copyPrimary() },
            CopyMenuItem(String(localized: "Copy on One Line"), isEnabled: ok) { [weak self] in self?.copyMinified() },
            CopyMenuItem(hasComments ? String(localized: "Copy As in File, with Comments") : String(localized: "Copy As in File")) { [weak self] in self?.copyAsInFile() },
        ]
        if isPlist {
            items.append(CopyMenuItem(String(localized: "Copy as JSON"), isEnabled: ok) { [weak self] in self?.copyPlistJSON() })
        }
        items += [
            CopyMenuItem(selection.count > 1 ? String(localized: "Copy \(selection.count) Nodes") : String(localized: "Copy Selection"),
                         shortcut: KeyboardShortcut("c"), isEnabled: ok && !selection.isEmpty, separatorBefore: true) { [weak self] in self?.copySelection() },
            CopyMenuItem(selection.count > 1 ? String(localized: "Copy Paths") : String(localized: "Copy Path"),
                         shortcut: KeyboardShortcut("c", modifiers: [.command, .option]), isEnabled: ok && !selection.isEmpty) { [weak self] in self?.copySelectedPaths() },
        ]
        return items
    }

    public func setChoice(_ c: XMLFormatChoice) {
        choice = c
        FileMemory.set(c == .auto ? nil : c.rawValue, shell.fileURL, "format")
        loadedOnce = false
        Task { await reload(shell.buffer.text) }
    }

    public func setPathFormat(_ f: XMLPathFormat) {
        if XMLPathFormat.plistFormats.contains(f) {
            plistPathFormat = f
            UserDefaults.standard.set(f.rawValue, forKey: "plistPathFormat")
        } else {
            xmlPathFormat = f
            UserDefaults.standard.set(f.rawValue, forKey: "xmlPathFormat")
        }
    }

    public func editorDecorations(for text: String, version: Int) -> SyntaxDecorations {
        SyntaxDecorations(version: version, tokens: XMLLexer.tokens(text), issues: issues.textIssues(for: text))
    }

    // MARK: Search

    var pathQueryPrefix: Character { isPlist ? ":" : "/" }

    func isPathQuery(_ q: String) -> Bool {
        q.hasPrefix("/") || (isPlist && q.hasPrefix(":"))
    }

    /// Resolves `/a/b[2]/@id`, or `:a:0:b` (also written `/a/0/b`) in a property list.
    func resolvePath(_ q: String) -> Int? {
        guard let tree else { return nil }
        var query = q
        if isPlist && q.hasPrefix("/") { query = ":" + q.dropFirst().replacingOccurrences(of: "/", with: ":") }
        return XMLPathQuery.resolve(query, in: tree)
    }

    public func runSearch() {
        shell.searchNote = nil
        let q = shell.query.trimmingCharacters(in: .whitespaces)
        guard let tree, tree.isParsed, q.count >= SearchEngine.minimumLength || isPathQuery(q) else {
            clearSearch()
            return
        }
        if isPathQuery(q) {
            clearSearch()
            if q.count > 1 { shell.searchNote = resolvePath(q) != nil ? String(localized: "Return to go") : String(localized: "No such path") }
            return
        }
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        let scope = shell.searchScope
        let target = tree
        let hide = !showComments
        let work: @Sendable () -> (hits: [TreeHit], counts: [Int: Int], keep: Set<Int>)? = {
            let hits = SearchEngine.search(target, query: q, scope: scope, hideComments: hide)
            if Task.isCancelled { return nil }
            var keep = Set<Int>()
            var counts: [Int: Int] = [:]
            for h in hits {
                keep.insert(h.node)
                var p = target.parent(h.node)
                while let x = p { counts[x, default: 0] += 1; keep.insert(x); p = target.parent(x) }
            }
            return (hits, counts, keep)
        }
        // Small documents search inline; large ones in the background, where a newer query cancels this one.
        guard target.nodeCount >= Self.backgroundSearchNodes else {
            if let r = work() { applySearch(r, generation: generation) }
            return
        }
        searchTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let r = work() else { return }
            await MainActor.run { self?.applySearch(r, generation: generation) }
        }
    }

    private func applySearch(_ r: (hits: [TreeHit], counts: [Int: Int], keep: Set<Int>), generation: Int) {
        guard generation == searchGeneration, let target = tree else { return }
        hits = r.hits
        hitNodes = Set(r.hits.map(\.node))
        hitCounts = r.counts
        filterKeep = r.keep
        let toOpen = SearchEngine.ancestorsToExpand(Array(r.hits.prefix(5000)), parent: { target.parent($0) }).subtracting([target.root])
        if !toOpen.isSubset(of: expanded) { expanded.formUnion(toOpen) }
        updateTextMatches()
        shell.matchCount = shell.contentMode == .text ? textMatches.count : hits.count
        shell.matchIndex = min(shell.matchIndex, max(0, shell.matchCount - 1))
        hitsVersion += 1
        revealCurrent()
    }

    private func clearSearch() {
        searchTask?.cancel()
        searchGeneration += 1
        if !hits.isEmpty || !textMatches.isEmpty { hitsVersion += 1 }
        hits = []
        hitCounts = [:]
        hitNodes = []
        filterKeep = []
        textMatches = []
        shell.matchCount = 0
        shell.matchIndex = 0
    }

    private func updateTextMatches() {
        let q = shell.query.trimmingCharacters(in: .whitespaces)
        if shell.contentMode == .text, shell.hasQuery, !isPathQuery(q) {
            let text = rawText || isPlist ? shell.buffer.text : (textModel()?.text ?? "")
            textMatches = SearchEngine.ranges(of: q, in: text)
        } else {
            textMatches = []
        }
    }

    public func stepMatch(_ delta: Int) {
        let n = shell.matchCount
        guard n > 0 else { return }
        shell.matchIndex = (shell.matchIndex + delta + n) % n
        revealCurrent()
    }

    private func revealCurrent() {
        guard shell.matchCount > 0 else { return }
        if shell.contentMode == .text {
            guard shell.matchIndex < textMatches.count else { return }
            let r = textMatches[shell.matchIndex]
            shell.requestReveal(utf16: r.location, length: r.length)
        } else if shell.matchIndex < hits.count {
            let h = hits[shell.matchIndex]
            selection = [h.node]
            focus = h.node
            treeReveal = (h.node, UUID())
        }
    }

    public func submitSearch() -> Bool {
        let q = shell.query.trimmingCharacters(in: .whitespaces)
        guard isPathQuery(q), tree != nil else { return false }
        if let id = resolvePath(q) {
            select(id)
            shell.show(String(localized: "Went to \(pathString(id))"))
        } else {
            shell.show(String(localized: "There is no such path in the document"))
            NSSound.beep()
        }
        return true
    }

    var currentHit: TreeHit? {
        shell.contentMode == .structured && shell.matchIndex < hits.count ? hits[shell.matchIndex] : nil
    }

    func hits(for node: Int) -> [TreeHit] {
        guard hitNodes.contains(node) else { return [] }
        return hits.filter { $0.node == node }
    }

    func hitCount(under node: Int) -> Int { hitCounts[node] ?? 0 }

    /// Containers with children: what Expand All opens.
    nonisolated static func foldable(_ tree: XMLTree) -> Set<Int> {
        Set((1..<max(1, tree.nodeCount)).filter { tree.node($0).isContainer && !tree.children($0).isEmpty })
    }

    /// The tree, or the folded text, is on screen (not the text as in the file).
    private var foldsShown: Bool {
        structuredAvailable && (shell.contentMode == .structured || (!rawText && tree?.mode == .xml))
    }
    public var canExpandAll: Bool { foldsShown && expanded.count < foldableCount }
    public var canCollapseAll: Bool { foldsShown && !expanded.isEmpty }

    // MARK: Commands

    public func perform(_ command: ReaderCommand) -> Bool {
        switch command {
        case .copySelection: copySelection()
        case .copyPath: copySelectedPaths()
        case .copyWhole: copyPrimary()
        case .copyWholeMinified: copyMinified()
        case .copyAsInFile: copyAsInFile()
        case .copyPlistAsJSON: copyPlistJSON()
        case .expandAll:
            guard tree != nil else { return true }
            expanded = expandAllStep()
        case .collapseAll:
            expanded = []
        case .toggleComments:
            showComments.toggle()
            UserDefaults.standard.set(showComments, forKey: "xmlShowComments")
            if shell.hasQuery { runSearch() }
        case .toggleRawText:
            guard rawText || !shell.buffer.hasLongLines else { return true }
            rawText.toggle()
            if rawText { shell.contentMode = .text }
        case .contentMode(let m):
            guard m == .text || structuredAvailable else { return true }
            shell.contentMode = m
            FileMemory.set(m.rawValue, shell.fileURL, "view")
            if shell.hasQuery { runSearch() }
            if let f = focus { select(f) }
        case .goToPath:
            let p = String(pathQueryPrefix)
            if !shell.query.hasPrefix(p) { shell.query = p }
            shell.searchPresented = true
        case .selectAll:
            selection = Set(visibleRows())
        default:
            return false
        }
        return true
    }

    public func fill(_ state: inout CommandState) {
        state.hasDates = hasDates
        state.rawText = rawText || isPlist
        state.rawTextAvailable = !isPlist && (rawText || !shell.buffer.hasLongLines)
        state.showComments = showComments
        state.isPlist = isPlist
        state.selectionCount = selection.count
    }

    // MARK: Views

    public func structuredView() -> some View {
        TreeOutlineView(model: self, accessibilityLabel: isPlist ? String(localized: "Property list tree") : String(localized: "XML tree"))
            .quickLookPreview(Binding(get: { self.previewURL }, set: { self.previewURL = $0 }))
            .modifier(TreeFloatingOutline(model: self))
    }

    func previewMedia(_ id: Int) -> Bool {
        guard let tree, analysis(id).media != nil, let v = tree.node(id).value, let url = localFile(v) else { return false }
        previewURL = previewURL == nil ? url : nil
        return true
    }

    public func textView() -> some View { XMLTextPane(model: self).modifier(TreeFloatingOutline(model: self)) }
    public var floatingOutlineShown: Bool { treeFloatingOutlineShown }
    public func outlineView() -> some View { StructureSidebar(model: self) }
    public func resultsView() -> some View { ResultsSidebar(model: self) }
    public func inspectorView() -> some View { XMLInspector(model: self) }
    public func statusView() -> some View { XMLStatusBar(model: self) }

    var rawDecorations: SyntaxDecorations { rawSyntax }
    var textSearch: SearchDecorations { SearchDecorations(matches: textMatches, current: textMatches.isEmpty ? nil : shell.matchIndex) }
}
