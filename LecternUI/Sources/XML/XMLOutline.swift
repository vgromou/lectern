import AppKit

/// XML and plist rows, tables and sidebar data for the shared tree view (port of `view` and `tableRow`).
extension XMLFormat {
    var filtering: Bool { shell.filterOnly && shell.hasQuery && !hits.isEmpty }

    func parentOfNode(_ id: Int) -> Int? {
        guard let tree, let p = tree.parent(id), p != tree.root else { return nil }
        return p
    }

    func outlineChildren(_ id: Int) -> [OutlineChild] {
        let kids = children(id)
        guard tables.contains(id), !filtering, isTableable(id) else { return kids.map { .node($0) } }
        // The table takes the place of the first record; other children stay rows.
        let recs = Set(records(id))
        var out: [OutlineChild] = []
        var placed = false
        for k in kids {
            if recs.contains(k) {
                if !placed { out.append(.table(id)); placed = true }
            } else {
                out.append(.node(k))
            }
        }
        return out
    }

    func isExpandable(_ id: Int) -> Bool {
        guard let tree = fastTree, tree.kind(id) == .element || tree.kind(id) == .document else { return false }
        if filtering || (!showComments && tree.mode == .xml) { return !children(id).isEmpty }
        return !tree.children(id).isEmpty
    }

    func toggleTable(_ id: Int) {
        if tables.contains(id) { tables.remove(id) } else { tables.insert(id); setExpanded(id, true) }
    }

    func copySelectionToPasteboard() { copySelection() }

    // MARK: Rows

    func rowContent(_ id: Int) -> RowContent {
        var c = RowContent()
        guard let tree, id < tree.nodeCount else { return c }
        let n = tree.node(id)
        c.pathText = pathString(id)
        c.pathGlyph = isPlist ? ":" : "/"
        c.copyTitle = copiesAsXML(id) ? String(localized: "Copy as XML") : String(localized: "Copy Value")
        let open = expanded.contains(id) || filtering
        let value = tree.displayValue(id)

        switch n.kind {
        case .attribute:
            let ns = n.name == "xmlns" || n.name.hasPrefix("xmlns:")
            c.runs = [RowRun("@", .tertiary), RowRun(n.name, ns ? .secondary : .attribute, field: .key), RowRun(" ", .plain),
                      RowRun("\"", .string), RowRun(value, .string, field: .value), RowRun("\"", .string)]
            c.typeName = ns ? String(localized: "namespace") : String(localized: "attribute")
            decorate(id, &c)
            return c
        case .text, .cdata:
            c.runs = [RowRun(n.kind == .cdata ? "#cdata" : "#text", .tertiary), RowRun("  ", .plain),
                      RowRun(value, n.kind == .cdata ? .comment : .plain, field: .value)]
            c.typeName = n.kind == .cdata ? "CDATA" : String(localized: "text")
            decorate(id, &c)
            return c
        case .comment:
            c.runs = [RowRun("<!-- ", .comment, italic: true), RowRun(value, .comment, field: .value, italic: true), RowRun(" -->", .comment, italic: true)]
            c.typeName = String(localized: "comment")
            return c
        case .processingInstruction:
            c.runs = [RowRun("<?" + n.name + " ", .secondary), RowRun(value, .secondary, field: .value), RowRun(" ?>", .secondary)]
            c.typeName = String(localized: "processing instruction")
            return c
        case .document, .element:
            break
        }

        if let type = n.plistType {
            if case .plist(.index(let i)) = n.step {
                c.runs = [RowRun(String(i), .secondary)]
            } else {
                c.runs = [RowRun(n.name, .key, field: .key, bold: true)]
            }
            c.runs.append(RowRun(":  ", .tertiary))
            c.typeName = Self.plistTypeName(type)
            switch type {
            case .dict, .array:
                let kids = tree.children(id)
                let (o, cl) = type == .dict ? ("{", "}") : ("[", "]")
                if kids.isEmpty {
                    c.runs.append(RowRun(o + cl, .secondary))
                } else {
                    if !open { c.runs.append(RowRun(o + " " + plistPreview(id) + " " + cl, .secondary)) }
                    c.hint = countText(id)
                }
                c.canTable = isTableable(id) && open && !filtering
                c.isTable = tables.contains(id)
            case .string:
                c.runs += [RowRun("\"", .string), RowRun(value, .string, field: .value), RowRun("\"", .string)]
            case .data:
                c.runs.append(RowRun(value, .secondary, field: .value))
                c.hint = String(localized: "\(Self.dataBytes(n.value ?? "")) bytes")
            case .true, .false:
                c.runs.append(RowRun(value, .literal, field: .value))
            case .date:
                c.runs.append(RowRun(value, .string, field: .value))
            case .integer, .real:
                c.runs.append(RowRun(value, .number, field: .value))
            }
            if !type.isContainer, type != .data { decorate(id, &c) }
            hitHint(id, open: open, &c)
            return c
        }

        // XML element: name (prefix dimmed), its text, a preview when folded.
        if !n.prefix.isEmpty, n.name.hasPrefix(n.prefix + ":") {
            c.runs = [RowRun(n.prefix + ":", .secondary, field: .key, bold: true), RowRun(String(n.name.dropFirst(n.prefix.count + 1)), .key, bold: true)]
        } else {
            c.runs = [RowRun(n.name, .key, field: .key, bold: true)]
        }
        c.typeName = String(localized: "element")
        if n.value != nil && !n.isEmpty {
            c.runs.append(RowRun("  ", .plain))
            c.runs.append(RowRun(value, n.isCDATA ? .comment : .plain, field: .value))
        }
        let kids = children(id)
        if !open && !kids.isEmpty {
            var parts: [String] = []
            var len = 0
            for a in kids where tree.node(a).kind == .attribute {
                let v = tree.node(a).value ?? ""
                let s = tree.node(a).name + "=\"" + (v.count > 18 ? String(v.prefix(17)) + "…" : v) + "\""
                if len + s.count > 60 && !parts.isEmpty { parts.append("…"); break }
                parts.append(s)
                len += s.count + 1
            }
            let others = kids.filter { tree.node($0).kind != .attribute }
            if !others.isEmpty && len < 60 {
                var names: [String] = []
                for k in others {
                    let kn = tree.node(k)
                    let s: String = switch kn.kind {
                    case .element: kn.name
                    case .comment: "<!--…-->"
                    case .processingInstruction: "<?…?>"
                    default: "#text"
                    }
                    if !names.contains(s) { names.append(s) }
                }
                parts.append("‹" + (names.count > 4 ? names.prefix(4).joined(separator: ", ") + ", …" : names.joined(separator: ", ")) + "›")
            }
            c.runs.append(RowRun((n.value != nil && !n.isEmpty ? "  " : "  ") + parts.joined(separator: " "), .secondary))
        }
        let ek = elementKids(id).count
        if ek > 0 {
            c.hint = String(localized: "\(ek) elements")
        } else if n.isEmpty && !tree.children(id).contains(where: { tree.node($0).kind == .attribute }) {
            c.hint = String(localized: "empty")
        }
        if n.isCDATA { c.hint = "CDATA" }
        if n.value != nil && !n.isEmpty { decorate(id, &c) }
        c.canTable = isTableable(id) && open && !filtering
        c.isTable = tables.contains(id)
        hitHint(id, open: open, &c)
        return c
    }

    private func hitHint(_ id: Int, open: Bool, _ c: inout RowContent) {
        let h = hitCount(under: id)
        guard h > 0 && !open else { return }
        c.hint += (c.hint.isEmpty ? "" : " · ") + String(localized: "\(h) matches")
    }

    /// Date hint, colour swatch, link and local image or video for a value.
    private func decorate(_ id: Int, _ c: inout RowContent) {
        guard let tree else { return }
        let a = analysis(id)
        if let d = a.date {
            c.hint = Formatting.rowDate(d, mode: shell.dateMode)
            c.hintTip = JSONFormat.dateTip(d)
            c.hintIsDate = true
            c.hintAccent = shell.dateMode == .local
        }
        if let col = a.color {
            c.swatch = NSColor(srgbRed: CGFloat(col.red) / 255, green: CGFloat(col.green) / 255, blue: CGFloat(col.blue) / 255, alpha: col.alpha)
        }
        c.url = a.url
        if let m = a.media, let v = tree.node(id).value {
            if let file = localFile(v) {
                if m == .image { c.thumbnail = file } else { c.hint = String(localized: "video · Space to preview") }
            } else {
                c.hint = m == .image ? String(localized: "image not found next to the file") : String(localized: "video not found next to the file")
            }
        }
    }

    /// `{ name: "Lectern", version: "1.0", … }` for a folded dict or array.
    func plistPreview(_ id: Int) -> String {
        guard let tree else { return "" }
        let isDict = tree.node(id).plistType == .dict || (id == tree.root && tree.plistRootType == .dict)
        var parts: [String] = []
        var len = 0
        for k in tree.children(id) {
            let n = tree.node(k)
            let v: String = switch n.plistType {
            case .dict: "{…}"
            case .array: "[…]"
            case .string: "\"" + ((n.value ?? "").count > 16 ? String((n.value ?? "").prefix(15)) + "…" : (n.value ?? "")) + "\""
            default: String((n.value ?? "").prefix(16))
            }
            let s = (isDict ? n.name + ": " : "") + v
            if len + s.count > 54 && !parts.isEmpty { parts.append("…"); break }
            parts.append(s)
            len += s.count + 2
        }
        return parts.joined(separator: ", ")
    }

    static func dataBytes(_ base64: String) -> Int {
        let b = base64.filter { !$0.isWhitespace }
        return b.count * 3 / 4 - (b.hasSuffix("==") ? 2 : b.hasSuffix("=") ? 1 : 0)
    }

    static func plistTypeName(_ t: PlistType) -> String {
        switch t {
        case .string: String(localized: "string")
        case .integer: String(localized: "integer")
        case .real: String(localized: "real")
        case .date: String(localized: "date")
        case .data: String(localized: "data")
        case .true, .false: String(localized: "boolean")
        case .dict: String(localized: "dictionary")
        case .array: String(localized: "array")
        }
    }

    // MARK: Tables

    func tableColumns(_ id: Int) -> [String] {
        guard let tree else { return [] }
        var out: [String] = []
        var seen = Set<String>()
        func add(_ s: String) { if seen.insert(s).inserted { out.append(s) } }
        let recs = records(id)
        if isPlist {
            for r in recs { for k in tree.children(r) { add(tree.node(k).name) } }
        } else {
            for r in recs { for k in tree.children(r) where tree.node(k).kind == .attribute && !tree.node(k).name.hasPrefix("xmlns") { add("@" + tree.node(k).name) } }
            for r in recs { for k in tree.children(r) where tree.node(k).kind == .element { add(tree.node(k).name) } }
        }
        return out
    }

    func tableRows(_ id: Int) -> [(id: Int, label: String)] {
        guard let tree else { return [] }
        return records(id).enumerated().map { i, r in (r, isPlist ? tree.node(r).name : String(i + 1)) }
    }

    func tableCell(row: Int, column: String) -> TableCellContent? {
        guard let tree else { return nil }
        let kids = tree.children(row)
        let found: Int?
        if isPlist {
            found = kids.first { tree.node($0).name == column }
        } else if column.hasPrefix("@") {
            let a = String(column.dropFirst())
            found = kids.first { tree.node($0).kind == .attribute && tree.node($0).name == a }
        } else {
            found = kids.first { tree.node($0).kind == .element && tree.node($0).name == column }
        }
        guard let x = found else { return nil }
        let n = tree.node(x)
        let a = analysis(x)
        var role: RowRole = .plain
        var text: String
        if let v = n.value, !n.isEmpty {
            text = XMLTree.collapseWhitespace(v)
            switch n.plistType {
            case .integer, .real: role = .number
            case .true, .false: role = .literal
            case .string, .date: role = .string
            case .data: role = .secondary
            default: role = n.kind == .attribute ? .string : .plain
            }
        } else if n.isEmpty {
            text = tree.children(x).filter { tree.node($0).kind == .attribute }.map { tree.node($0).name + "=\"" + (tree.node($0).value ?? "") + "\"" }.joined(separator: " ")
            role = .secondary
        } else if let t = n.plistType {
            text = t == .dict ? "{\(tree.children(x).count)}" : "[\(tree.children(x).count)]"
            role = .secondary
        } else {
            text = "‹\(elementKids(x).count)›"
            role = .secondary
        }
        var help = text
        if let d = a.date {
            help = text + "\n" + JSONFormat.dateTip(d)
            text = Formatting.rowDate(d, mode: shell.dateMode)
        }
        let thumb = a.media == .image ? n.value.flatMap(localFile) : nil
        return TableCellContent(node: x, text: text, role: role, help: help, thumbnail: thumb)
    }

    func openInspectorForCell(_ id: Int) -> Bool {
        let a = analysis(id)
        return a.date != nil || a.color != nil || a.url != nil || a.embeddedJSON || a.media != nil
    }

    // MARK: Sidebars

    var isParsedTree: Bool { tree?.isParsed ?? false }
    var flatDocumentText: String {
        isPlist ? String(localized: "No nested dictionaries or arrays: every value is at the top level.")
            : String(localized: "No nested elements: everything is at the top level.")
    }
    var keysScopeTitle: String { isPlist ? String(localized: "Keys") : String(localized: "Names") }

    func hitText(_ hit: TreeHit) -> String {
        guard let tree else { return "" }
        return hit.field == .key ? tree.node(hit.node).name : tree.displayValue(hit.node)
    }

    /// Containers down to the third level (port of `walkO`): plist dicts and arrays, XML elements with child elements.
    var structureEntries: [StructureEntry] {
        _ = treeVersion
        let key = "\(docVersion)|\(isPlist)"
        if let c = structureCache, c.key == key { return c.entries }
        let entries = computeStructureEntries()
        structureCache = (key, entries)
        return entries
    }

    private func computeStructureEntries() -> [StructureEntry] {
        guard let tree, tree.isParsed else { return [] }
        var out: [StructureEntry] = []
        let plist = isPlist
        let limit = 500
        var maxDepth = 2
        func walk(_ id: Int, _ depth: Int) {
            var recsSet: Set<Int>?
            func isRecord(_ k: Int) -> Bool {
                if recsSet == nil { recsSet = Set(records(id)) }
                return recsSet!.contains(k)
            }
            for k in tree.children(id) where tree.kind(k) == .element {
                if out.count >= limit { return }
                let n = tree.node(k)
                let isCont = plist ? (n.plistType?.isContainer ?? false) : !elementKids(k).isEmpty
                guard isCont else { continue }
                var label = n.name
                var sub: String?
                if plist {
                    if case .plist(.index(let i)) = n.step {
                        label = "[\(i)]"
                        sub = tree.children(k).first { c in
                            let name = tree.node(c).name
                            return (name.hasSuffix("Name") || name == "name" || name == "title" || name.hasSuffix("Identifier")) && tree.node(c).value != nil
                        }.flatMap { tree.node($0).value }
                    }
                } else {
                    if let a = tree.children(k).first(where: { tree.node($0).kind == .attribute && ["id", "name", "key", "title"].contains(tree.node($0).name) }) {
                        sub = tree.node(a).value
                    } else if isRecord(k), let t = elementKids(k).first(where: { ["title", "name"].contains(tree.node($0).name) && tree.node($0).value != nil }) {
                        sub = tree.node(t).value
                    }
                }
                let icon = plist ? (n.plistType == .dict ? "{}" : "[]") : "‹›"
                let count = plist ? tree.children(k).count : elementKids(k).count
                out.append(StructureEntry(id: k, depth: depth, icon: icon, label: label, sub: sub, count: count))
                if depth < maxDepth { walk(k, depth + 1) }
            }
        }
        // A big document would be cut off part way: show fewer levels so every top-level element is listed.
        while true {
            out = []
            walk(tree.root, 0)
            if out.count < limit || maxDepth == 0 { return out }
            maxDepth -= 1
        }
    }
}
