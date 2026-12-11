import SwiftUI
import AppKit

// MARK: Table

/// An array of objects as a table: columns are the union of keys; cells select their node.
struct JSONTableView: View {
    let model: JSONFormat
    let arrayID: Int

    struct Row: Identifiable {
        let id: Int
        let index: Int
    }

    struct Column: Identifiable, Hashable {
        let id: String
    }

    var body: some View {
        if let doc = model.doc {
            let rows = doc.children(arrayID).enumerated().map { Row(id: $0.element, index: $0.offset) }
            let columns = Self.columns(doc, rows.map(\.id))
            Table(rows, selection: Binding(get: { model.selection }, set: { model.selection = $0; model.focus = $0.first })) {
                TableColumn("#") { (r: Row) in
                    Text("\(r.index)").foregroundStyle(.secondary).monospacedDigit()
                }
                .width(min: 24, ideal: 32, max: 48)
                TableColumnForEach(columns) { col in
                    TableColumn(col.id) { (r: Row) in
                        cell(doc, row: r.id, key: col.id)
                    }
                    .width(min: 50, ideal: 120)
                }
            }
            .tableStyle(.bordered(alternatesRowBackgrounds: true))
            .font(.system(size: model.shell.fontSize - 1, design: .monospaced))
            .clipShape(.rect(cornerRadius: 8))
        }
    }

    static func columns(_ doc: JSONDocument, _ items: [Int]) -> [Column] {
        var seen = Set<String>()
        var out: [Column] = []
        for it in items where doc.kind(it) == .object {
            for k in doc.children(it) {
                if case .key(let s) = doc.segment(k), seen.insert(s).inserted { out.append(Column(id: s)) }
            }
        }
        return out
    }

    @ViewBuilder func cell(_ doc: JSONDocument, row: Int, key: String) -> some View {
        if let child = doc.children(row).first(where: { if case .key(let s) = doc.segment($0) { return s == key } else { return false } }) {
            Button {
                model.select(child, reveal: false)
                if !model.analysis(child).isEmpty || doc.kind(child) == .string && model.analysis(child).embeddedJSON {
                    model.shell.inspectorShown = true
                }
            } label: {
                HStack(spacing: 4) {
                    if let m = model.analysis(child).media, m == .image, let url = model.localFile(doc.stringValue(child)), let img = NSImage(contentsOf: url) {
                        Image(nsImage: img).resizable().scaledToFit().frame(width: 16, height: 16).clipShape(.rect(cornerRadius: 2))
                    }
                    Text(cellText(doc, child)).foregroundStyle(cellColor(doc, child)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(cellHelp(doc, child))
        } else {
            Text("").help(String(localized: "no key"))
        }
    }

    func cellText(_ doc: JSONDocument, _ id: Int) -> String {
        switch doc.kind(id) {
        case .object: "{\(doc.childCount(id))}"
        case .array: "[\(doc.childCount(id))]"
        case .string:
            if let d = model.analysis(id).date { Formatting.rowDate(d, mode: model.shell.dateMode) } else { doc.displayValue(id) }
        default: doc.rawValue(id)
        }
    }

    func cellHelp(_ doc: JSONDocument, _ id: Int) -> String {
        if doc.kind(id) == .string, model.analysis(id).date != nil { return doc.stringValue(id) }
        return model.pathString(id)
    }

    func cellColor(_ doc: JSONDocument, _ id: Int) -> Color {
        switch doc.kind(id) {
        case .string: Palette.color("SyntaxString")
        case .number: Palette.color("SyntaxNumber")
        case .bool, .null: Palette.color("SyntaxLiteral")
        default: .secondary
        }
    }
}

// MARK: Text pane

/// Text view: folded pretty JSON (folds shared with the tree), the raw file, or the raw text with errors.
struct JSONTextPane: View {
    let model: JSONFormat

    var body: some View {
        let shell = model.shell
        if model.structuredAvailable && !model.rawText, let m = model.textModel() {
            let selected = IndexSet(model.selection.compactMap { m.nodeLine[$0] })
            SourceTextView(
                text: m.text, fontSize: shell.fontSize,
                syntax: SyntaxDecorations(version: m.text.hashValue, tokens: m.tokens),
                search: model.textSearch, reveal: shell.reveal,
                lineNumbers: m.lineNumbers, folds: m.folds, selectedLines: selected,
                onToggleFold: { line, recursive in
                    guard line < m.lineNode.count else { return }
                    model.toggle(m.lineNode[line], recursive: recursive)
                },
                onClickLine: { line, flags in
                    guard line < m.lineNode.count else { return }
                    let id = m.lineNode[line]
                    if flags.contains(.command) {
                        if model.selection.contains(id) { model.selection.remove(id) } else { model.selection.insert(id) }
                    } else {
                        model.selection = [id]
                    }
                    model.focus = id
                })
        } else {
            SourceTextView(
                text: shell.buffer.text, fontSize: shell.fontSize, syntax: model.rawDecorations,
                search: model.textSearch, reveal: shell.reveal)
        }
    }
}

// MARK: Sidebars

/// Structure: objects and arrays down to the third level, with counts and search hit badges.
struct JSONStructureSidebar: View {
    let model: JSONFormat

    struct Entry: Identifiable {
        let id: Int
        let depth: Int
        let label: String
        let sub: String?
    }

    var entries: [Entry] {
        guard let doc = model.doc, doc.isParsed, let root = doc.root, doc.isContainer(root) else { return [] }
        var out: [Entry] = []
        func walk(_ id: Int, depth: Int) {
            for k in model.children(id) where doc.isContainer(k) && doc.childCount(k) > 0 {
                let label: String = {
                    if case .index(let i) = doc.segment(k) { return "[\(i)]" }
                    return doc.keyText(k)
                }()
                out.append(Entry(id: k, depth: depth, label: label, sub: model.itemLabel(k)))
                if depth < 2 && out.count < 2000 { walk(k, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        return out
    }

    var body: some View {
        let list = entries
        List(selection: Binding<Int?>(get: { model.focus }, set: { if let id = $0 { model.select(id) } })) {
            Section(String(localized: "Structure")) {
                ForEach(list) { e in
                    HStack(spacing: 6) {
                        Text(model.doc?.kind(e.id) == .object ? "{}" : "[]")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(e.label).lineLimit(1)
                        if let sub = e.sub { Text(sub).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer(minLength: 4)
                        let hits = model.hitCount(under: e.id)
                        if hits > 0 {
                            Text("\(hits)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 5)
                                .background(Palette.color("SearchMatch"), in: .capsule)
                                .foregroundStyle(.black)
                        } else {
                            Text("\(model.doc?.childCount(e.id) ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, CGFloat(e.depth) * 14)
                    .tag(e.id)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.doc?.isParsed != true {
                ContentUnavailableView(String(localized: "No Structure"), systemImage: "exclamationmark.triangle",
                                       description: Text(String(localized: "The file isn’t parsed. The error is shown in the window.")))
            } else if list.isEmpty {
                ContentUnavailableView(String(localized: "Flat Document"), systemImage: "list.bullet",
                                       description: Text(String(localized: "No nested objects or arrays: every value is at the top level.")))
            }
        }
    }
}

/// Search results with scope switch and the "Only matches in tree" filter.
struct JSONResultsSidebar: View {
    let model: JSONFormat

    var body: some View {
        @Bindable var shell = model.shell
        VStack(alignment: .leading, spacing: 8) {
            Picker(String(localized: "Scope"), selection: $shell.searchScope) {
                Text(String(localized: "All")).tag(SearchScope.all)
                Text(String(localized: "Keys")).tag(SearchScope.keys)
                Text(String(localized: "Values")).tag(SearchScope.values)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Toggle(String(localized: "Only matches in tree"), isOn: $shell.filterOnly)
                .disabled(!shell.hasQuery)
                .onChange(of: shell.filterOnly) { model.runSearch() }
            List(selection: Binding<Int?>(get: { shell.matchIndex }, set: { if let i = $0 { shell.matchIndex = i; model.stepMatch(0) } })) {
                ForEach(Array(model.hits.prefix(1000).enumerated()), id: \.offset) { i, h in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.pathString(h.node)).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        snippet(h).lineLimit(1)
                    }
                    .tag(i)
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if model.hits.isEmpty {
                    Text(hint).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 10)
    }

    var hint: String {
        if model.shell.query.hasPrefix("$") { return String(localized: "The query starts with $, so it is a path. Press Return in the search field.") }
        if model.shell.hasQuery { return String(localized: "No matches") }
        return String(localized: "Search with the field in the toolbar. Matches in keys and values appear here with their paths.")
    }

    func snippet(_ h: TreeHit) -> Text {
        guard let doc = model.doc else { return Text("") }
        let text = h.field == .key ? doc.keyText(h.node) : doc.displayValue(h.node)
        let ns = text as NSString
        guard NSMaxRange(h.range) <= ns.length else { return Text(text) }
        let start = max(0, h.range.location - 24)
        let pre = (start > 0 ? "…" : "") + ns.substring(with: NSRange(location: start, length: h.range.location - start))
        let hit = ns.substring(with: h.range)
        let post = ns.substring(from: NSMaxRange(h.range))
        var a = AttributedString(pre)
        var b = AttributedString(hit)
        b.backgroundColor = Palette.color("SearchMatch")
        b.foregroundColor = .black
        a.append(b)
        a.append(AttributedString(post))
        return Text(a).font(.callout.monospaced())
    }
}

// MARK: Status bar

/// Bottom overlays: format menu, date switch, path bar.
struct JSONStatusBar: View {
    let model: JSONFormat

    var formatLabel: String {
        let mode = model.doc?.mode.displayName ?? "JSON"
        return model.choice == .auto ? String(localized: "Format: \(mode) (auto)") : String(localized: "Format: \(mode)")
    }

    var formatNote: String {
        guard model.choice == .auto else { return String(localized: "Format chosen manually for this file.") }
        switch model.autoMode {
        case .jsonc: return String(localized: "Auto: the file has comments or trailing commas, so it opened as JSONC.")
        case .jsonLines: return String(localized: "Auto: one JSON value per line, so it opened as JSON Lines.")
        default: return String(localized: "Auto: strict JSON, RFC 8259.")
        }
    }

    var body: some View {
        @Bindable var shell = model.shell
        HStack(alignment: .bottom, spacing: 8) {
            FormatMenuCapsule(
                label: formatLabel,
                note: formatNote,
                choices: [
                    (JSONFormatChoice.auto, String(localized: "Auto"), model.autoMode.displayName),
                    (.json, "JSON", String(localized: "strict")),
                    (.jsonc, "JSONC", String(localized: "comments, trailing commas")),
                    (.jsonLines, "JSON Lines", String(localized: "one value per line")),
                ],
                selection: model.choice,
                pick: { model.setChoice($0) })
            if model.hasDates && model.structuredAvailable {
                DateModeSwitch(mode: $shell.dateMode)
            }
            Spacer(minLength: 8)
            if model.structuredAvailable {
                PathBar(
                    crumbs: crumbs, prefix: prefix,
                    formats: JSONPathFormat.allCases.map { f in (f, f.displayName, samplePath(f)) },
                    selected: model.pathFormat,
                    select: { model.select($0) },
                    copy: { model.perform(.copyPath) },
                    pickFormat: { model.setPathFormat($0) })
                .layoutPriority(1)
            }
        }
    }

    func samplePath(_ f: JSONPathFormat) -> String {
        guard let doc = model.doc, let id = model.focus, id < doc.nodeCount else { return "" }
        return f.format(doc.path(id))
    }

    var prefix: String? {
        model.selection.count > 1 ? String(localized: "\(model.selection.count) selected ·") : nil
    }

    var crumbs: [PathCrumb] {
        guard let doc = model.doc, let id = model.focus, id < doc.nodeCount else { return [] }
        var chain: [Int] = []
        var cur: Int? = id
        while let c = cur, doc.parent(c) != nil { chain.append(c); cur = doc.parent(c) }
        chain.reverse()
        let pieces = model.pathFormat.pieces(doc.path(id))
        // pieces may start with a root piece ("$", "data"); align from the end.
        let offset = pieces.count - chain.count
        var out: [PathCrumb] = []
        if offset == 1, let root = doc.root, !pieces[0].isEmpty { out.append(PathCrumb(id: root, title: pieces[0])) }
        for (i, c) in chain.enumerated() {
            let p = i + offset
            out.append(PathCrumb(id: c, title: p >= 0 && p < pieces.count ? pieces[p] : doc.keyText(c), help: model.pathString(c)))
        }
        return out
    }
}
