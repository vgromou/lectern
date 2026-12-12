import SwiftUI
import AppKit
import QuickLook

/// Lectern JSON: tree, folded text, tables, inspector, formats and Fix on top of the shared shell.
/// YAML files use the same tree; their Text view is the YAML source.
@Observable @MainActor
public final class JSONFormat: ReaderFormat, TreeSidebarModel {
    public let shell: ShellState

    public private(set) var doc: JSONDocument?
    public private(set) var choice: JSONFormatChoice
    public var pathFormat: JSONPathFormat
    public var sortKeys = false { didSet { treeVersion += 1 } }
    public var rawText = false
    public var expanded: Set<Int> = [] { didSet { expansionVersion += 1 } }
    public var selection: Set<Int> = []
    /// The node the path bar and inspector describe (last clicked).
    public var focus: Int?
    public var tables: Set<Int> = [] { didSet { treeVersion += 1 } }
    /// Bumps when the tree must reload its rows.
    public private(set) var treeVersion = 0
    public private(set) var expansionVersion = 0
    /// Scroll the tree to a node.
    public var treeReveal: (node: Int, id: UUID)?
    /// Local media shown with Quick Look (Space).
    public var previewURL: URL?

    public private(set) var hits: [TreeHit] = []
    private(set) var hitCounts: [Int: Int] = [:]
    private(set) var hitNodes: Set<Int> = []
    private(set) var filterKeep: Set<Int> = []
    private(set) var textMatches: [NSRange] = []

    private(set) var fix: JSONRepair.Result?
    private(set) var canOpenAsJSONC = false
    public private(set) var hasDates = false
    /// The mode Auto picks for this file (shown in the format menu).
    public private(set) var autoMode: JSONMode = .json
    /// Formats in the format menu that cannot read this file (shown disabled).
    public private(set) var unfitChoices: Set<JSONFormatChoice> = []
    /// Containers with children: what Expand All opens.
    private var foldableCount = 0
    private var full: [Int32] = []
    private var analysisCache: [Int: ValueAnalysis] = [:]
    private var cachedText: (key: String, model: JSONTextModel)?
    @ObservationIgnored private var cachedYAMLMap: (version: Int, map: YAMLTextMap)?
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
        choice = FileMemory.value(shell.fileURL, "format", default: JSONFormatChoice.auto)
        pathFormat = .jsonPath
        if let raw = UserDefaults.standard.string(forKey: "jsonPathFormat"), let f = JSONPathFormat(rawValue: raw) { pathFormat = f }
        sortKeys = UserDefaults.standard.bool(forKey: "jsonSortKeys")
    }

    // MARK: Loading

    public func reload(_ text: String) async {
        reloadGeneration += 1
        let generation = reloadGeneration
        let choice = self.choice
        let name = shell.fileName
        let start = Date()
        let result = await Task.detached(priority: .userInitiated) { () -> (JSONDocument, [Int32], JSONRepair.Result?, Bool, Bool, [SyntaxToken], JSONMode, Int) in
            let bytes = Array(text.utf8)
            let doc = JSONParser.parse(bytes: bytes, choice: choice, fileName: name)
            var fix: JSONRepair.Result?
            var jsonc = false
            var tokens: [SyntaxToken] = []
            if doc.mode == .yaml {
                tokens = YAMLLexer.tokens(bytes: bytes)
            } else if !doc.isParsed {
                tokens = JSONLexer.tokens(bytes: bytes)
                if doc.mode == .json, JSONParser.parse(bytes: bytes, choice: .jsonc).isParsed { jsonc = true }
                if doc.mode != .jsonLines { fix = JSONRepair.repair(text) }
            }
            let full = doc.isParsed && doc.mode != .yaml ? JSONTextModel.fullLineCounts(doc) : []
            let dates = doc.isParsed && JSONFormat.scanForDates(doc)
            let auto = choice == .auto ? doc.mode : JSONParser.parse(bytes: bytes, choice: .auto, fileName: name).mode
            let foldable = doc.isParsed ? (0..<doc.nodeCount).count { doc.isContainer($0) && doc.childCount($0) > 0 } : 0
            return (doc, full, fix, jsonc, dates, tokens, auto, foldable)
        }.value
        // Undo right after Fix, or a format change while a parse runs: only the newest text counts.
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
        let (newDoc, full, fix, jsonc, dates, tokens, auto, foldable) = result
        autoMode = auto
        foldableCount = foldable
        let oldCount = doc?.nodeCount
        doc = newDoc
        self.full = full
        self.fix = fix
        canOpenAsJSONC = jsonc
        hasDates = dates
        analysisCache.removeAll()
        cachedText = nil
        cachedYAMLMap = nil
        docVersion += 1
        rawSyntax = SyntaxDecorations(version: docVersion, tokens: tokens, issues: newDoc.issues.textIssues(for: text))
        if !loadedOnce || oldCount != newDoc.nodeCount {
            if newDoc.isParsed { loadedOnce = true }
            resetState()
        } else {
            dropStaleIDs()
        }
        treeVersion += 1
        let known = (newDoc.mode, newDoc.isParsed)
        Task { await checkChoices(text, known: known, generation: generation) }
    }

    /// Finds the formats that cannot read the text, so the format menu can disable them. Runs after the
    /// document is shown. When no format reads the file, all stay available.
    func checkChoices(_ text: String, known: (JSONMode, Bool), generation: Int) async {
        let unfit = await Task.detached(priority: .utility) { () -> Set<JSONFormatChoice> in
            guard text.utf8.count <= 32 << 20 else { return [] }
            let bytes = Array(text.utf8)
            var reads: [JSONMode: Bool] = [known.0: known.1]
            for mode in [JSONMode.json, .jsonc, .jsonLines, .yaml] where reads[mode] == nil {
                // JSONC reads everything strict JSON reads.
                reads[mode] = mode == .jsonc && reads[.json] == true ? true : JSONParser.parse(bytes: bytes, mode: mode).isParsed
            }
            guard reads.values.contains(true) else { return [] }
            return Set(JSONFormatChoice.allCases.filter { c in c.fixedMode.map { reads[$0] == false } ?? false })
        }.value
        guard generation == reloadGeneration else { return }
        unfitChoices = unfit
    }

    /// Keeps selection, folds and tables only for node ids the current document has.
    private func dropStaleIDs() {
        let n = doc?.nodeCount ?? 0
        if let f = focus, f >= n { focus = nil }
        if selection.contains(where: { $0 >= n }) { selection = selection.filter { $0 < n } }
        if expanded.contains(where: { $0 >= n }) { expanded = expanded.filter { $0 < n } }
        if tables.contains(where: { $0 >= n }) { tables = tables.filter { $0 < n } }
    }

    /// True when `id` names a node of the current document.
    func isValid(_ id: Int) -> Bool {
        guard let doc else { return false }
        return id >= 0 && id < doc.nodeCount
    }

    private func resetState() {
        guard let doc, doc.isParsed, let root = doc.root else {
            expanded = []
            selection = []
            focus = nil
            tables = []
            return
        }
        var e: Set<Int> = [root]
        for k in doc.children(root) where doc.isContainer(k) && doc.childCount(k) > 0 {
            e.insert(k)
            if doc.kind(k) == .array, doc.childCount(k) > 0, doc.isContainer(doc.child(k, at: 0)) { e.insert(doc.child(k, at: 0)) }
        }
        if doc.mode == .jsonLines || (doc.yaml?.documentCount ?? 0) > 1, doc.childCount(root) > 0 { e.insert(doc.child(root, at: 0)) }
        expanded = e
        tables = []
        let kids = doc.children(root)
        let pick = kids.first { doc.kind($0) == .array && doc.childCount($0) > 0 && doc.isContainer(doc.child($0, at: 0)) }
            .map { doc.child($0, at: 0) } ?? kids.first
        selection = pick.map { [$0] } ?? []
        focus = pick
    }

    nonisolated static func scanForDates(_ doc: JSONDocument) -> Bool {
        var checked = 0
        for id in 0..<doc.nodeCount where checked < 20_000 {
            let k = doc.kind(id)
            guard k == .string || k == .number else { continue }
            checked += 1
            let key: String? = { if case .key(let s) = doc.segment(id) { return s } else { return nil } }()
            let a = k == .string ? ValueAnalyzer.analyze(string: doc.stringValue(id), key: key) : ValueAnalyzer.analyze(number: doc.rawValue(id), key: key)
            if a.date != nil { return true }
        }
        return false
    }

    // MARK: Values

    public func key(of id: Int) -> String? {
        guard let doc, id >= 0, id < doc.nodeCount, case .key(let s) = doc.segment(id) else { return nil }
        return s
    }

    public func analysis(_ id: Int) -> ValueAnalysis {
        if let a = analysisCache[id] { return a }
        guard let doc, id >= 0, id < doc.nodeCount else { return ValueAnalysis() }
        let a: ValueAnalysis
        switch doc.kind(id) {
        case .string: a = ValueAnalyzer.analyze(string: doc.stringValue(id), key: key(of: id))
        case .number: a = ValueAnalyzer.analyze(number: doc.rawValue(id), key: key(of: id))
        default: a = ValueAnalysis()
        }
        analysisCache[id] = a
        return a
    }

    /// Local file next to the document for a relative media path.
    public func localFile(_ path: String) -> URL? {
        guard let base = shell.fileURL?.deletingLastPathComponent(), !path.contains("://") else { return nil }
        let url = base.appendingPathComponent(path).standardizedFileURL
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The file is YAML (read into the same tree).
    public var isYAML: Bool { doc?.mode == .yaml }

    /// The YAML facts of a node: anchor, alias, tag, comments.
    func yamlInfo(_ id: Int) -> YAMLNodeInfo? {
        guard let y = doc?.yaml, id >= 0, id < y.info.count else { return nil }
        return y.info[id]
    }

    /// The node an alias copies: the last node before it with that anchor.
    func anchorNode(for id: Int) -> Int? {
        guard let y = doc?.yaml, let name = yamlInfo(id)?.alias else { return nil }
        var x = min(id, y.info.count) - 1
        while x >= 0 {
            if y.info[x].anchor == name { return x }
            x -= 1
        }
        return y.info.firstIndex { $0.anchor == name }
    }

    public func countText(_ id: Int) -> String {
        guard let doc else { return "" }
        let n = doc.childCount(id)
        return doc.kind(id) == .object ? String(localized: "\(n) keys") : String(localized: "\(n) items")
    }

    /// Children in display order (sorted keys, search filter).
    public func children(_ id: Int) -> [Int] {
        guard let doc else { return [] }
        var k = doc.children(id)
        if sortKeys && doc.kind(id) == .object { k = JSONSorting.sortedKeys(doc, k) }
        if filtering { k = k.filter { filterKeep.contains($0) } }
        return k
    }

    public var topLevel: [Int] {
        guard let doc, let root = doc.root else { return [] }
        return doc.isContainer(root) ? children(root) : [root]
    }

    /// An array of objects that can be shown as a table.
    public func isTableable(_ id: Int) -> Bool {
        guard let doc, doc.kind(id) == .array else { return false }
        let n = doc.childCount(id)
        guard n >= 2 else { return false }
        var objects = 0
        for i in 0..<min(n, 200) where doc.kind(doc.child(id, at: i)) == .object { objects += 1 }
        return objects * 10 >= min(n, 200) * 8
    }

    public func pathString(_ id: Int) -> String {
        guard let doc, id >= 0, id < doc.nodeCount else { return "" }
        return pathFormat.format(doc.path(id))
    }

    /// Short label for array items in the Structure sidebar: id, name, title, sku or event.
    public func itemLabel(_ id: Int) -> String? {
        guard let doc, doc.kind(id) == .object else { return nil }
        for k in doc.children(id) {
            if case .key(let s) = doc.segment(k), ["id", "name", "title", "sku", "event"].contains(s), !doc.isContainer(k) {
                return doc.stringValue(k)
            }
        }
        return nil
    }

    // MARK: Selection

    public func select(_ id: Int, reveal: Bool = true) {
        guard let doc else { return }
        var e = expanded
        var p = doc.parent(id)
        while let x = p { e.insert(x); p = doc.parent(x) }
        if e != expanded { expanded = e }
        selection = [id]
        focus = id
        if reveal {
            treeReveal = (id, UUID())
            if shell.contentMode == .text, isYAML, let map = yamlTextMap(), let line = yamlLine(id) {
                shell.requestReveal(utf16: map.lines.starts[min(line, map.lines.starts.count - 1)])
            } else if shell.contentMode == .text, let line = textModel()?.nodeLine[id], let m = cachedText?.model {
                let lines = UTF16Lines(m.text)
                shell.requestReveal(utf16: lines.starts[min(line, lines.starts.count - 1)])
            }
        }
    }

    public func toggle(_ id: Int, recursive: Bool) {
        guard let doc else { return }
        let open = !expanded.contains(id)
        if recursive {
            var e = expanded
            let end = id + doc.subtreeSize(id)
            for x in id..<end where doc.isContainer(x) { if open { e.insert(x) } else { e.remove(x) } }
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

    func textModel() -> JSONTextModel? {
        guard let doc, doc.isParsed, doc.mode != .yaml else { return nil }
        let key = "\(docVersion)|\(expansionVersion)|\(sortKeys)"
        if let c = cachedText, c.key == key { return c.model }
        let m = JSONTextModel.build(doc, expanded: expanded, sortKeys: sortKeys, full: full)
        cachedText = (key, m)
        return m
    }

    /// YAML Text view: the source with a node for every line (for clicks) and UTF-16 line starts.
    func yamlTextMap() -> YAMLTextMap? {
        guard let doc, doc.isParsed, let y = doc.yaml else { return nil }
        if let c = cachedYAMLMap, c.version == docVersion { return c.map }
        let m = YAMLTextMap(doc, y)
        cachedYAMLMap = (docVersion, m)
        return m
    }

    /// 0-based line of the node in the YAML source.
    func yamlLine(_ id: Int) -> Int? {
        guard let doc, doc.yaml != nil, id >= 0, id < doc.nodeCount else { return nil }
        return doc.line(id) - 1
    }

    // MARK: Copy

    func valueText(_ id: Int) -> String {
        guard let doc else { return "" }
        switch doc.kind(id) {
        case .string: return doc.stringValue(id)
        case .object where doc.mode == .yaml, .array where doc.mode == .yaml: return YAMLEmitter.format(doc, node: id)
        case .object, .array: return JSONFormatter.format(doc, node: id, sortedKeys: false)
        default: return doc.rawValue(id)
        }
    }

    public func copyValue(_ id: Int) {
        shell.copy(valueText(id), toast: String(localized: "Value copied"))
    }

    public func copyPath(_ id: Int) {
        shell.copy(pathString(id), toast: String(localized: "Path copied"))
    }

    func copySelection() {
        guard let doc else { return }
        // Drop descendants of selected nodes.
        let ids = selection.sorted().filter { id in !selection.contains { $0 != id && doc.isAncestor($0, of: id) } }
        guard !ids.isEmpty else { return }
        if ids.count == 1 { copyValue(ids[0]); return }
        let parents = Set(ids.compactMap { doc.parent($0) })
        let text: String
        if doc.mode == .yaml {
            let mapping = parents.count == 1 && parents.first.map { doc.kind($0) == .object } == true
            text = YAMLEmitter.formatMembers(doc, ids, asMapping: mapping)
        } else if parents.count == 1, let p = parents.first, doc.kind(p) == .object {
            text = "{\n" + ids.map { id in
                "  " + JSONString.quote(key(of: id) ?? "") + ": " + JSONFormatter.format(doc, node: id).replacingOccurrences(of: "\n", with: "\n  ")
            }.joined(separator: ",\n") + "\n}"
        } else {
            text = "[\n" + ids.map { "  " + JSONFormatter.format(doc, node: $0).replacingOccurrences(of: "\n", with: "\n  ") }.joined(separator: ",\n") + "\n]"
        }
        shell.copy(text, toast: String(localized: "\(ids.count) nodes copied"))
    }

    func copySelectedPaths() {
        let ids = selection.sorted()
        guard !ids.isEmpty else { return }
        shell.copy(ids.map(pathString).joined(separator: "\n"), toast: ids.count == 1 ? String(localized: "Path copied") : String(localized: "\(ids.count) paths copied"))
    }

    // MARK: ReaderFormat

    public var issues: [ParseIssue] { doc?.issues ?? [] }
    public var structuredAvailable: Bool { doc?.isParsed ?? false }
    public var canFix: Bool { fix != nil && !isYAML }
    public var fixCount: Int { fix?.changes.count ?? 0 }
    public var statsText: String {
        guard let doc, doc.isParsed, let root = doc.root else { return doc?.mode.displayName ?? "" }
        if doc.mode == .jsonLines { return String(localized: "\(doc.childCount(root)) lines") }
        if let y = doc.yaml, y.documentCount > 1 { return String(localized: "\(y.documentCount) documents") }
        return doc.isContainer(root) ? countText(root) : doc.mode.displayName
    }
    public var supportsFolding: Bool { true }
    /// The tree, or the folded text, is on screen (not the text as in the file).
    private var foldsShown: Bool { structuredAvailable && (shell.contentMode == .structured || !rawText) }
    public var canExpandAll: Bool { foldsShown && !(isYAML && shell.contentMode == .text) && expanded.count < foldableCount }
    public var canCollapseAll: Bool {
        guard foldsShown, !(isYAML && shell.contentMode == .text), let root = doc?.root else { return false }
        return expanded.contains { $0 != root }
    }
    public var inspectorAvailable: Bool { structuredAvailable }
    public var outlineTitle: String { String(localized: "Structure") }
    public var searchPrompt: String { String(localized: "Key, value or $.path") }
    public var copyPrimaryTitle: String { isYAML ? String(localized: "Copy YAML") : String(localized: "Copy JSON") }

    public func copyPrimary() {
        guard let doc, doc.isParsed else { shell.copy(shell.buffer.text); return }
        if doc.mode == .yaml {
            shell.copy(YAMLEmitter.formatDocument(doc), toast: String(localized: "YAML copied"))
            return
        }
        shell.copy(JSONFormatter.formatDocument(doc), toast: String(localized: "JSON copied"))
    }

    /// The YAML document as indented JSON.
    func copyAsJSON() {
        guard let doc, doc.isParsed else { return }
        shell.copy(JSONFormatter.formatDocument(doc), toast: String(localized: "JSON copied"))
    }

    public func copyMenuItems() -> [CopyMenuItem] {
        let ok = structuredAvailable
        if isYAML {
            return [
                CopyMenuItem(String(localized: "Copy YAML"), isEnabled: ok) { [weak self] in self?.copyPrimary() },
                CopyMenuItem(String(localized: "Copy as JSON"), isEnabled: ok) { [weak self] in self?.copyAsJSON() },
                CopyMenuItem(String(localized: "Copy as JSON on One Line"), isEnabled: ok) { [weak self] in self?.copyMinified() },
                CopyMenuItem(String(localized: "Copy As in File")) { [weak self] in self?.copyAsInFile() },
                CopyMenuItem(String(localized: "Copy Selection"), shortcut: KeyboardShortcut("c"), isEnabled: ok && !selection.isEmpty, separatorBefore: true) { [weak self] in self?.copySelection() },
                CopyMenuItem(String(localized: "Copy Path"), shortcut: KeyboardShortcut("c", modifiers: [.command, .option]), isEnabled: ok && !selection.isEmpty) { [weak self] in self?.copySelectedPaths() },
            ]
        }
        return [
            CopyMenuItem(String(localized: "Copy JSON"), isEnabled: ok) { [weak self] in self?.copyPrimary() },
            CopyMenuItem(String(localized: "Copy on One Line"), isEnabled: ok) { [weak self] in self?.copyMinified() },
            CopyMenuItem(String(localized: "Copy As in File")) { [weak self] in self?.copyAsInFile() },
            CopyMenuItem(String(localized: "Copy Selection"), shortcut: KeyboardShortcut("c"), isEnabled: ok && !selection.isEmpty, separatorBefore: true) { [weak self] in self?.copySelection() },
            CopyMenuItem(String(localized: "Copy Path"), shortcut: KeyboardShortcut("c", modifiers: [.command, .option]), isEnabled: ok && !selection.isEmpty) { [weak self] in self?.copySelectedPaths() },
        ]
    }

    func copyMinified() {
        guard let doc, doc.isParsed else { return }
        // A YAML stream with several documents becomes one JSON array.
        let text = doc.mode == .yaml ? JSONFormatter.format(doc, node: doc.root ?? 0, minified: true) : JSONFormatter.formatDocument(doc, minified: true)
        shell.copy(text, toast: String(localized: "Copied on one line"))
    }

    func copyAsInFile() {
        shell.copy(shell.buffer.text, toast: String(localized: "Copied as in file"))
    }

    public var errorActions: [CopyMenuItem] {
        guard canOpenAsJSONC else { return [] }
        return [CopyMenuItem("JSONC") { [weak self] in self?.setChoice(.jsonc) }]
    }

    public func setChoice(_ c: JSONFormatChoice) {
        choice = c
        FileMemory.set(c == .auto ? nil : c.rawValue, shell.fileURL, "format")
        loadedOnce = false
        Task { await reload(shell.buffer.text) }
    }

    public func setPathFormat(_ f: JSONPathFormat) {
        pathFormat = f
        UserDefaults.standard.set(f.rawValue, forKey: "jsonPathFormat")
    }

    public func editorDecorations(for text: String, version: Int) -> SyntaxDecorations {
        let tokens = isYAML ? YAMLLexer.tokens(text) : JSONLexer.tokens(text)
        return SyntaxDecorations(version: version, tokens: tokens, issues: issues.textIssues(for: text))
    }

    // MARK: Search

    public func runSearch() {
        shell.searchNote = nil
        let q = shell.query.trimmingCharacters(in: .whitespaces)
        guard let doc, doc.isParsed, q.count >= SearchEngine.minimumLength || q.hasPrefix("$") else {
            clearSearch()
            return
        }
        if q.hasPrefix("$") {
            clearSearch()
            let parsed = JSONPathQuery.parse(q)
            if q.count > 1 { shell.searchNote = parsed.resolve(in: doc) != nil ? String(localized: "Return to go") : String(localized: "No such path") }
            return
        }
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        let scope = shell.searchScope
        let target = doc
        let sorted = sortKeys
        let work: @Sendable () -> (hits: [TreeHit], counts: [Int: Int], keep: Set<Int>)? = {
            let hits = SearchEngine.search(target, query: q, scope: scope, sortedKeys: sorted)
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
        guard generation == searchGeneration, let target = doc else { return }
        hits = r.hits
        hitNodes = Set(r.hits.map(\.node))
        hitCounts = r.counts
        filterKeep = r.keep
        let toOpen = SearchEngine.ancestorsToExpand(Array(r.hits.prefix(5000)), parent: { target.parent($0) })
        if !toOpen.isSubset(of: expanded) { expanded.formUnion(toOpen) }
        updateTextMatches()
        shell.matchCount = shell.contentMode == .text ? textMatches.count : hits.count
        shell.matchIndex = min(shell.matchIndex, max(0, shell.matchCount - 1))
        treeVersion += 1
        revealCurrent()
    }

    private func clearSearch() {
        searchTask?.cancel()
        searchGeneration += 1
        if !hits.isEmpty || !textMatches.isEmpty { treeVersion += 1 }
        hits = []
        hitCounts = [:]
        hitNodes = []
        filterKeep = []
        textMatches = []
        shell.matchCount = 0
        shell.matchIndex = 0
    }

    private func updateTextMatches() {
        if shell.contentMode == .text, shell.hasQuery, !shell.query.hasPrefix("$") {
            let text = rawText || isYAML ? shell.buffer.text : (textModel()?.text ?? "")
            textMatches = SearchEngine.ranges(of: shell.query.trimmingCharacters(in: .whitespaces), in: text)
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
        guard q.hasPrefix("$"), let doc else { return false }
        if let id = JSONPathQuery.parse(q).resolve(in: doc) {
            select(id)
            shell.show(String(localized: "Went to \(pathString(id))"))
        } else {
            NSSound.beep()
        }
        return true
    }

    /// Current search hit, for highlighting in rows.
    var currentHit: TreeHit? {
        shell.contentMode == .structured && shell.matchIndex < hits.count ? hits[shell.matchIndex] : nil
    }

    func hits(for node: Int) -> [TreeHit] {
        guard hitNodes.contains(node) else { return [] }
        return hits.filter { $0.node == node }
    }

    func hitCount(under node: Int) -> Int { hitCounts[node] ?? 0 }

    // MARK: Commands

    public func perform(_ command: ReaderCommand) -> Bool {
        switch command {
        case .copySelection: copySelection()
        case .copyPath: copySelectedPaths()
        case .copyWhole: copyPrimary()
        case .copyWholeMinified: copyMinified()
        case .copyAsInFile: copyAsInFile()
        case .expandAll:
            guard let doc else { return true }
            expanded = Set((0..<doc.nodeCount).filter { doc.isContainer($0) && doc.childCount($0) > 0 })
        case .collapseAll:
            guard let doc, let root = doc.root else { return true }
            expanded = [root]
        case .toggleSortKeys:
            sortKeys.toggle()
            UserDefaults.standard.set(sortKeys, forKey: "jsonSortKeys")
            if shell.hasQuery { runSearch() }
        case .toggleRawText:
            guard !isYAML else { return true }
            rawText.toggle()
            if rawText { shell.contentMode = .text }
        case .contentMode(let m):
            guard m == .text || structuredAvailable else { return true }
            shell.contentMode = m
            FileMemory.set(m.rawValue, shell.fileURL, "view")
            if shell.hasQuery { runSearch() }
            if let f = focus { select(f) }
        case .fix:
            guard let fix else { return true }
            shell.buffer.replace(with: fix.text)
            shell.buffer.fixDescription = fix.changes.map(\.localizedText)
            shell.contentMode = .structured
        case .goToPath:
            if !shell.query.hasPrefix("$") { shell.query = "$." }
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
        state.sortKeys = sortKeys
        state.rawText = rawText || isYAML
        state.rawTextAvailable = !isYAML
        state.isYAML = isYAML
        state.selectionCount = selection.count
    }

    // MARK: Views

    public func structuredView() -> some View {
        TreeOutlineView(model: self, accessibilityLabel: isYAML ? String(localized: "YAML tree") : String(localized: "JSON tree"))
            .quickLookPreview(Binding(get: { self.previewURL }, set: { self.previewURL = $0 }))
            .modifier(TreeFloatingOutline(model: self))
    }

    /// Space on a row with a local image or video: preview it. Returns false when there is nothing to show.
    func previewMedia(_ id: Int) -> Bool {
        guard let doc, doc.kind(id) == .string, analysis(id).media != nil, let url = localFile(doc.stringValue(id)) else { return false }
        previewURL = previewURL == nil ? url : nil
        return true
    }

    public func textView() -> some View { JSONTextPane(model: self).modifier(TreeFloatingOutline(model: self)) }
    public var floatingOutlineShown: Bool { treeFloatingOutlineShown }

    public func outlineView() -> some View { StructureSidebar(model: self) }

    public func resultsView() -> some View { ResultsSidebar(model: self) }

    public func inspectorView() -> some View { JSONInspector(model: self) }

    public func statusView() -> some View { JSONStatusBar(model: self) }

    // Text pane data
    var rawDecorations: SyntaxDecorations { rawSyntax }
    var textSearch: SearchDecorations { SearchDecorations(matches: textMatches, current: textMatches.isEmpty ? nil : shell.matchIndex) }
}

extension JSONRepair.Change {
    /// "Line 4: Added a comma after "0.3.0"".
    public var localizedText: String {
        let what: String
        switch kind {
        case .addedComma(let t): what = String(localized: "Added a comma after \(t)")
        case .removedComma(let c): what = String(localized: "Removed the extra comma before “\(c)”")
        case .removedTrailingComma: what = String(localized: "Removed the extra comma at the end")
        case .addedClosingBracket(let c): what = String(localized: "Added the closing “\(c)”")
        }
        return String(localized: "Line \(line): \(what)")
    }
}

/// Lines of a YAML source and the node each line belongs to (the deepest node starting on it, or the one above).
nonisolated struct YAMLTextMap: Sendable {
    let lines: UTF16Lines
    /// 0-based line → node.
    let lineNode: [Int]

    init(_ doc: JSONDocument, _ y: YAMLSource) {
        lines = UTF16Lines(String(decoding: y.bytes, as: UTF8.self))
        let count = y.lineIndex.lineCount
        var map = [Int](repeating: -1, count: count)
        var skipUntil = -1
        let start = y.documentCount > 1 ? 1 : 0
        if start < doc.nodeCount {
            for id in start..<doc.nodeCount {
                if id < skipUntil { continue }
                let line = doc.line(id) - 1
                if line >= 0, line < count { map[line] = id }
                // Copies made by an alias point into the anchored node's lines: skip them.
                if y.info[id].alias != nil { skipUntil = id + doc.subtreeSize(id) }
            }
        }
        var last = doc.root ?? 0
        for l in 0..<count {
            if map[l] >= 0 { last = map[l] } else { map[l] = last }
        }
        lineNode = map
    }
}
