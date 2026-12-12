import SwiftUI

/// Inspector: details of the selected node by value type. Every row copies on click.
struct JSONInspector: View {
    let model: JSONFormat

    var body: some View {
        InspectorPanel(shell: model.shell) {
            content
        }
    }

    @ViewBuilder private var content: some View {
        if let doc = model.doc, doc.isParsed {
            if model.selection.count > 1 {
                InspectorPathList(
                    title: String(localized: "\(model.selection.count) nodes"),
                    paths: model.selection.filter { $0 < doc.nodeCount }.sorted().prefix(50).map { ($0, model.pathString($0)) },
                    select: { model.select($0) })
            } else if let id = model.focus, id < doc.nodeCount {
                NodeDetails(model: model, doc: doc, id: id)
            } else {
                Text(String(localized: "Nothing selected")).foregroundStyle(.secondary)
            }
        } else {
            Text(String(localized: "Nothing selected")).foregroundStyle(.secondary)
        }
    }
}

private struct NodeDetails: View {
    let model: JSONFormat
    let doc: JSONDocument
    let id: Int

    var title: String {
        switch doc.segment(id) {
        case .key(let k): k
        case .index(let i): "[\(i)]"
        case nil: model.shell.fileName
        }
    }

    var typeName: String {
        let yaml = doc.yaml != nil
        return switch doc.kind(id) {
        case .object: yaml ? String(localized: "Mapping") : String(localized: "Object")
        case .array: yaml ? String(localized: "List") : String(localized: "Array")
        case .string: String(localized: "String")
        case .number: String(localized: "Number")
        case .bool: String(localized: "Boolean")
        case .null: "null"
        }
    }

    var body: some View {
        // The document can be replaced (Fix, Undo, another format) before this view is rebuilt.
        if model.doc === doc && id < doc.nodeCount {
            details
        }
    }

    @ViewBuilder private var details: some View {
        InspectorHeader(
            title: title, type: typeName, path: model.pathString(id),
            copyHelp: !doc.isContainer(id) ? String(localized: "Copy Value")
                : doc.yaml != nil ? String(localized: "Copy as YAML (⌥ — as JSON on one line)") : String(localized: "Copy as JSON (⌥ — on one line)")
        ) {
            let oneLine = NSEvent.modifierFlags.contains(.option)
            if doc.isContainer(id), doc.yaml != nil, !oneLine {
                model.copyValue(id)
            } else if doc.isContainer(id) {
                model.shell.copy(JSONFormatter.format(doc, node: id, minified: oneLine))
            } else {
                model.copyValue(id)
            }
        }
        let a = model.analysis(id)
        switch doc.kind(id) {
        case .object, .array: container
        case .number: number
        case .string: string(a)
        default: EmptyView()
        }
        if let d = a.date { dateRows(d) }
        if doc.yaml != nil { yamlDetails }
    }

    // MARK: YAML

    @ViewBuilder private var yamlDetails: some View {
        if let info = model.yamlInfo(id) {
            let rows = yamlRows(info)
            if !rows.isEmpty { InfoRows(shell: model.shell, rows: rows) }
            if info.alias != nil, let anchor = model.anchorNode(for: id) {
                InspectorWideButton(title: String(localized: "Go to Anchor")) { model.select(anchor) }
            }
            let comment = [info.comment, info.lineComment].compactMap { $0 }.joined(separator: "\n")
            if !comment.isEmpty {
                InfoRows(shell: model.shell, rows: [(String(localized: "Comment"), comment)])
            }
        }
    }

    private func yamlRows(_ info: YAMLNodeInfo) -> [(String, String)] {
        var rows: [(String, String)] = []
        if let a = info.anchor { rows.append((String(localized: "Anchor"), "&" + a)) }
        if let a = info.alias { rows.append((String(localized: "Alias of"), "*" + a)) }
        if let t = info.tag { rows.append((String(localized: "Tag"), t)) }
        switch info.style {
        case .literal: rows.append((String(localized: "Style"), String(localized: "Literal block (|)")))
        case .folded: rows.append((String(localized: "Style"), String(localized: "Folded block (>)")))
        case .singleQuoted: rows.append((String(localized: "Style"), String(localized: "Single-quoted")))
        case .doubleQuoted: rows.append((String(localized: "Style"), String(localized: "Double-quoted")))
        default: break
        }
        if !doc.isContainer(id) { rows.append((String(localized: "Line in file"), Formatting.count(doc.line(id)))) }
        return rows
    }

    // MARK: Cards

    @ViewBuilder private var container: some View {
        let n = doc.childCount(id)
        let size = JSONFormatter.oneLineSize(doc, id)
        InfoRows(shell: model.shell, rows: [
            (doc.kind(id) == .object ? String(localized: "Keys") : String(localized: "Items"), Formatting.count(n)),
            (String(localized: "Depth"), Formatting.count(depth())),
            (String(localized: "On one line"), Formatting.fileSize(size)),
            (String(localized: "Line in file"), Formatting.count(doc.line(id))),
        ] + composition())
        if model.isTableable(id) {
            InspectorWideButton(title: model.tables.contains(id) ? String(localized: "Show as Tree") : String(localized: "Show as Table")) {
                if model.tables.contains(id) { model.tables.remove(id) } else { model.tables.insert(id); model.setExpanded(id, true) }
            }
        }
    }

    private func depth() -> Int {
        var maxDepth = 0
        let base = doc.depth(id)
        let end = id + doc.subtreeSize(id)
        for x in id..<end { maxDepth = max(maxDepth, doc.depth(x) - base) }
        return maxDepth
    }

    private func composition() -> [(String, String)] {
        guard doc.kind(id) == .array else { return [] }
        var counts: [JSONKind: Int] = [:]
        for k in doc.children(id) { counts[doc.kind(k), default: 0] += 1 }
        let order: [JSONKind] = [.object, .array, .string, .number, .bool, .null]
        let text = counts.sorted { $0.value != $1.value ? $0.value > $1.value : order.firstIndex(of: $0.key)! < order.firstIndex(of: $1.key)! }.map { kind, n -> String in
            switch kind {
            case .object: String(localized: "\(n) objects")
            case .array: String(localized: "\(n) arrays")
            case .string: String(localized: "\(n) strings")
            case .number: String(localized: "\(n) numbers")
            case .bool: String(localized: "\(n) booleans")
            case .null: "\(n) null"
            }
        }.joined(separator: ", ")
        return [(String(localized: "Contents"), text)]
    }

    @ViewBuilder private var number: some View {
        let raw = doc.rawValue(id)
        InfoRows(shell: model.shell, rows: [
            (String(localized: "As in file"), raw),
            (String(localized: "As double"), NumberText.asDouble(raw)),
        ])
        if doc.isUnsafeInteger(id) {
            Label(String(localized: "Above 2⁵³: a plain JSON.parse would round this number."), systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder private func string(_ a: ValueAnalysis) -> some View {
        ValueCards(analysis: a, text: doc.stringValue(id), shell: model.shell, localFile: model.localFile, preview: { model.previewURL = $0 })
    }

    @ViewBuilder private func dateRows(_ d: DateInfo) -> some View {
        DateRows(date: d, raw: doc.kind(id) == .string ? doc.stringValue(id) : doc.rawValue(id), shell: model.shell)
    }
}
