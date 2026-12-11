import SwiftUI

/// Inspector: details of the selected node by value type. Every row copies on click.
struct JSONInspector: View {
    let model: JSONFormat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }

    @ViewBuilder private var content: some View {
        if let doc = model.doc, doc.isParsed {
            if model.selection.count > 1 {
                Text(String(localized: "\(model.selection.count) nodes")).font(.headline)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.selection.sorted().prefix(50), id: \.self) { id in
                        Button(model.pathString(id)) { model.select(id) }
                            .buttonStyle(.link)
                            .font(.callout.monospaced())
                            .lineLimit(1)
                    }
                }
            } else if let id = model.focus, id < doc.nodeCount {
                NodeDetails(model: model, doc: doc, id: id)
            } else {
                Text(String(localized: "Nothing selected")).foregroundStyle(.secondary)
            }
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
        switch doc.kind(id) {
        case .object: String(localized: "Object")
        case .array: String(localized: "Array")
        case .string: String(localized: "String")
        case .number: String(localized: "Number")
        case .bool: String(localized: "Boolean")
        case .null: "null"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).lineLimit(2)
                Text(typeName).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    let oneLine = NSEvent.modifierFlags.contains(.option)
                    if doc.isContainer(id) {
                        model.shell.copy(JSONFormatter.format(doc, node: id, minified: oneLine))
                    } else {
                        model.copyValue(id)
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help(doc.isContainer(id) ? String(localized: "Copy as JSON (⌥ — on one line)") : String(localized: "Copy Value"))
            }
            Text(model.pathString(id)).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
        let a = model.analysis(id)
        switch doc.kind(id) {
        case .object, .array: container
        case .number: number
        case .string: string(a)
        default: EmptyView()
        }
        if let d = a.date { dateRows(d) }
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
            Button(model.tables.contains(id) ? String(localized: "Show as Tree") : String(localized: "Show as Table")) {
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
