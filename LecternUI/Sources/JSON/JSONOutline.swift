import AppKit

/// JSON rows, tables and actions for the shared tree view.
extension JSONFormat {
    var filtering: Bool { shell.filterOnly && shell.hasQuery && !hits.isEmpty }

    func outlineChildren(_ id: Int) -> [OutlineChild] {
        if tables.contains(id), !filtering, isTableable(id) { return [.table(id)] }
        return children(id).map { .node($0) }
    }

    func isExpandable(_ id: Int) -> Bool {
        guard let doc else { return false }
        return doc.isContainer(id) && doc.childCount(id) > 0
    }

    func toggleTable(_ id: Int) {
        if tables.contains(id) { tables.remove(id) } else { tables.insert(id); setExpanded(id, true) }
    }

    func copySelectionToPasteboard() { copySelection() }

    // MARK: Rows

    func rowContent(_ id: Int) -> RowContent {
        var c = RowContent()
        guard let doc, id < doc.nodeCount else { return c }
        c.pathText = pathString(id)
        c.pathGlyph = pathFormat == .pointer ? "/" : pathFormat == .jq ? "." : "$."
        if let p = doc.parent(id) {
            if doc.kind(p) == .object {
                c.runs.append(RowRun(doc.keyText(id), .key, field: .key, bold: true))
            } else {
                c.runs.append(RowRun(doc.keyText(id), .secondary))
            }
            c.runs.append(RowRun(":  ", .tertiary))
        }
        let yaml = yamlInfo(id)
        if let y = yaml {
            if let a = y.alias { c.runs.append(RowRun("*" + a + "  ", .literal)) }
            if let a = y.anchor { c.runs.append(RowRun("&" + a + "  ", .tertiary)) }
            if let t = y.tag { c.runs.append(RowRun(t + "  ", .tertiary)) }
        }
        let open = expanded.contains(id) || filtering
        switch doc.kind(id) {
        case .object, .array:
            let (o, cl) = doc.kind(id) == .object ? ("{", "}") : ("[", "]")
            let n = doc.childCount(id)
            if n == 0 {
                c.runs.append(RowRun(o + cl, .secondary))
            } else if !open {
                c.runs.append(RowRun(o + " " + JSONFormatter.preview(doc, id) + " " + cl, .secondary))
            }
            if n > 0 { c.hint = countText(id) }
            let h = hitCount(under: id)
            if h > 0 && !open { c.hint += " · " + String(localized: "\(h) matches") }
            if yaml != nil {
                c.typeName = doc.kind(id) == .object ? String(localized: "mapping") : String(localized: "list")
                c.copyTitle = String(localized: "Copy as YAML")
            } else {
                c.typeName = doc.kind(id) == .object ? String(localized: "object") : String(localized: "array")
                c.copyTitle = String(localized: "Copy as JSON")
            }
            c.canTable = isTableable(id) && open && !filtering
        case .string:
            c.runs.append(RowRun("\"", .string))
            c.runs.append(RowRun(doc.displayValue(id), .string, field: .value))
            c.runs.append(RowRun("\"", .string))
            c.typeName = String(localized: "string, \(doc.stringValue(id).count) characters")
            let a = analysis(id)
            if let d = a.date { applyDate(d, to: &c) }
            if a.embeddedJSON {
                let inner = JSONParser.parse(doc.stringValue(id), choice: .json)
                if let r = inner.root {
                    let n = inner.childCount(r)
                    c.hint = String(localized: "JSON in string") + " · " + (inner.kind(r) == .object ? String(localized: "\(n) keys") : String(localized: "\(n) items"))
                }
            }
            if let col = a.color {
                c.swatch = NSColor(srgbRed: CGFloat(col.red) / 255, green: CGFloat(col.green) / 255, blue: CGFloat(col.blue) / 255, alpha: col.alpha)
            }
            c.url = a.url
            if let m = a.media {
                if let file = localFile(doc.stringValue(id)) {
                    if m == .image { c.thumbnail = file } else { c.hint = String(localized: "video · Space to preview") }
                } else {
                    c.hint = m == .image ? String(localized: "image not found next to the file") : String(localized: "video not found next to the file")
                }
            }
        case .number:
            c.runs.append(RowRun(doc.rawValue(id), .number, field: .value))
            c.typeName = String(localized: "number")
            if doc.isUnsafeInteger(id) {
                c.hint = String(localized: "above 2⁵³, shown exactly")
                c.hintTip = String(localized: "A plain JSON.parse would round it to \(NumberText.asDouble(doc.rawValue(id)))")
            }
            if let d = analysis(id).date { applyDate(d, to: &c) }
        case .bool, .null:
            c.runs.append(RowRun(doc.rawValue(id), .literal, field: .value))
            c.typeName = doc.kind(id) == .bool ? String(localized: "boolean") : "null"
        }
        if let lc = yaml?.lineComment { c.runs.append(RowRun("   # " + lc, .comment)) }
        return c
    }

    func applyDate(_ d: DateInfo, to c: inout RowContent) {
        c.hint = Formatting.rowDate(d, mode: shell.dateMode)
        c.hintTip = Self.dateTip(d)
        c.hintIsDate = true
        c.hintAccent = shell.dateMode == .local
    }

    static func dateTip(_ d: DateInfo) -> String {
        var parts: [String] = []
        if let off = d.fileOffsetMinutes, let tz = TimeZone(secondsFromGMT: off * 60) {
            parts.append(String(localized: "Original: \(Formatting.longDate(d.date, zone: tz)) \(DateInfo.offsetLabel(off))"))
        } else if d.source == .unixSeconds || d.source == .unixMilliseconds {
            parts.append(String(localized: "Original: Unix time"))
        } else {
            parts.append(String(localized: "Original: time zone not specified"))
        }
        parts.append(Formatting.relative(d.date))
        parts.append(String(localized: "Click to switch between local and original time"))
        return parts.joined(separator: "\n")
    }

    // MARK: Tables

    func tableColumns(_ id: Int) -> [String] {
        guard let doc else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        for it in doc.children(id) where doc.kind(it) == .object {
            for k in doc.children(it) {
                if case .key(let s) = doc.segment(k), seen.insert(s).inserted { out.append(s) }
            }
        }
        return out
    }

    func tableRows(_ id: Int) -> [(id: Int, label: String)] {
        guard let doc else { return [] }
        return doc.children(id).enumerated().map { ($0.element, String($0.offset)) }
    }

    func tableCell(row: Int, column: String) -> TableCellContent? {
        guard let doc, let child = doc.children(row).first(where: { if case .key(let s) = doc.segment($0) { return s == column } else { return false } }) else { return nil }
        let a = analysis(child)
        let text: String
        let role: RowRole
        switch doc.kind(child) {
        case .object: text = "{\(doc.childCount(child))}"; role = .secondary
        case .array: text = "[\(doc.childCount(child))]"; role = .secondary
        case .string:
            text = a.date.map { Formatting.rowDate($0, mode: shell.dateMode) } ?? doc.displayValue(child)
            role = .string
        case .number: text = doc.rawValue(child); role = .number
        case .bool, .null: text = doc.rawValue(child); role = .literal
        }
        let help = a.date != nil ? doc.stringValue(child) : pathString(child)
        let thumb = a.media == .image ? localFile(doc.stringValue(child)) : nil
        return TableCellContent(node: child, text: text, role: role, help: help, thumbnail: thumb)
    }

    func openInspectorForCell(_ id: Int) -> Bool {
        let a = analysis(id)
        return a.date != nil || a.color != nil || a.url != nil || a.embeddedJSON || a.media != nil
    }

    // MARK: Sidebars

    func parentOfNode(_ id: Int) -> Int? { doc?.parent(id) }
    var isParsedTree: Bool { doc?.isParsed ?? false }
    var flatDocumentText: String { String(localized: "No nested objects or arrays: every value is at the top level.") }
    var keysScopeTitle: String { String(localized: "Keys") }
    var pathQueryPrefix: Character { "$" }

    func hitText(_ hit: TreeHit) -> String {
        guard let doc else { return "" }
        return hit.field == .key ? doc.keyText(hit.node) : doc.displayValue(hit.node)
    }

    static let structureLimit = 2000

    /// Objects and arrays down to the third level, labelled with id/name/title/sku/event of array items.
    var structureEntries: [StructureEntry] {
        _ = treeVersion
        let key = "\(docVersion)|\(sortKeys)"
        if let c = structureCache, c.key == key { return c.entries }
        let entries = computeStructureEntries()
        structureCache = (key, entries)
        return entries
    }

    private func computeStructureEntries() -> [StructureEntry] {
        guard let doc, doc.isParsed, let root = doc.root, doc.isContainer(root) else { return [] }
        var out: [StructureEntry] = []
        var maxDepth = 2
        func walk(_ id: Int, depth: Int) {
            for k in children(id) where doc.isContainer(k) && doc.childCount(k) > 0 {
                if out.count >= Self.structureLimit { return }
                let label: String = {
                    if case .index(let i) = doc.segment(k) { return "[\(i)]" }
                    return doc.keyText(k)
                }()
                out.append(StructureEntry(id: k, depth: depth, icon: doc.kind(k) == .object ? "{}" : "[]", label: label, sub: itemLabel(k), count: doc.childCount(k)))
                if depth < maxDepth && out.count < Self.structureLimit { walk(k, depth: depth + 1) }
            }
        }
        // A big document would be cut off part way: show fewer levels so every top-level item is listed.
        while true {
            out = []
            walk(root, depth: 0)
            if out.count < Self.structureLimit || maxDepth == 0 { return out }
            maxDepth -= 1
        }
    }
}
