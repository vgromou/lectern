import SwiftUI

/// Inspector for XML and property lists: namespace, counts, depth, line in file and what the value is.
struct XMLInspector: View {
    let model: XMLFormat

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
        if let tree = model.tree, tree.isParsed {
            if model.selection.count > 1 {
                Text(String(localized: "\(model.selection.count) nodes")).font(.headline)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.selection.sorted().prefix(40), id: \.self) { id in
                        Button(model.pathString(id)) { model.select(id) }
                            .buttonStyle(.link)
                            .font(.callout.monospaced())
                            .lineLimit(1)
                    }
                }
            } else if let id = model.focus, id < tree.nodeCount, id != tree.root {
                XMLNodeDetails(model: model, tree: tree, id: id)
            } else {
                Text(String(localized: "Nothing selected")).foregroundStyle(.secondary)
            }
        }
    }
}

private struct XMLNodeDetails: View {
    let model: XMLFormat
    let tree: XMLTree
    let id: Int

    var node: LecternKit.XMLNode { tree.node(id) }

    var title: String {
        switch node.kind {
        case .attribute: return "@" + node.name
        case .element:
            if case .plist(.index(let i)) = node.step { return String(localized: "Item \(i)") }
            return node.name
        default: return typeName.prefix(1).uppercased() + typeName.dropFirst()
        }
    }

    var typeName: String { model.rowContent(id).typeName }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).lineLimit(2)
                Text(typeName).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    if model.copiesAsXML(id) {
                        let oneLine = NSEvent.modifierFlags.contains(.option)
                        model.shell.copy(XMLSerializer.format(tree, node: id, minified: oneLine), toast: String(localized: "Element copied as XML"))
                    } else {
                        model.copyValue(id)
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help(model.copiesAsXML(id) ? String(localized: "Copy XML (⌥ — on one line)") : String(localized: "Copy Value"))
            }
            Text(model.pathString(id)).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
        let a = model.analysis(id)
        if let v = node.value, !node.isEmpty, node.kind != .comment, node.kind != .processingInstruction,
           node.plistType == nil || node.plistType == .string || node.plistType == .date {
            ValueCards(analysis: a, text: v, shell: model.shell, localFile: model.localFile, preview: { model.previewURL = $0 })
        }
        if let d = a.date {
            DateRows(date: d, raw: node.value ?? "", shell: model.shell)
        }
        let rows = infoRows(a)
        if !rows.isEmpty { InfoRows(shell: model.shell, rows: rows) }
        if model.isTableable(id) {
            Button(model.tables.contains(id) ? String(localized: "Show as Tree") : String(localized: "Show as Table")) {
                model.toggleTable(id)
            }
            .disabled(insideTable != nil)
            .help(insideTable.map { String(localized: "Inside the “\(tree.node($0).name)” table. Show that as a tree first.") } ?? "")
        }
    }

    /// The nearest ancestor shown as a table.
    var insideTable: Int? {
        var p = tree.parent(id)
        var found: Int?
        while let x = p { if model.tables.contains(x) { found = x }; p = tree.parent(x) }
        return found
    }

    func infoRows(_ a: ValueAnalysis) -> [(String, String)] {
        var rows: [(String, String)] = []
        let n = node
        if n.kind == .attribute {
            if n.name == "xmlns" {
                rows.append((String(localized: "Declares"), String(localized: "default namespace")))
            } else if n.name.hasPrefix("xmlns:") {
                rows.append((String(localized: "Declares"), String(localized: "prefix “\(String(n.name.dropFirst(6)))”")))
            } else if !n.namespaceURI.isEmpty {
                rows.append((String(localized: "Namespace"), n.namespaceURI))
            }
        }
        if n.kind == .element && n.plistType == nil {
            if !n.namespaceURI.isEmpty { rows.append((String(localized: "Namespace"), n.namespaceURI)) }
            let attrs = tree.children(id).filter { tree.node($0).kind == .attribute }.count
            let els = model.elementKids(id).count
            if attrs > 0 { rows.append((String(localized: "Attributes"), "\(attrs)")) }
            if els > 0 {
                rows.append((String(localized: "Child elements"), "\(els)"))
                rows.append((String(localized: "Depth inside"), "\(model.depthInside(id))"))
            }
            let recs = model.records(id)
            if !recs.isEmpty { rows.append((String(localized: "Repeats"), "<\(tree.node(recs[0]).name)> × \(recs.count)")) }
        }
        if let t = n.plistType {
            if t.isContainer {
                rows.append((t == .dict ? String(localized: "Keys") : String(localized: "Items"), "\(tree.children(id).count)"))
                rows.append((String(localized: "Depth inside"), "\(model.depthInside(id))"))
            }
            if t == .data {
                rows.append((String(localized: "Size"), String(localized: "\(XMLFormat.dataBytes(n.value ?? "")) bytes")))
                rows.append(("Base64", n.value ?? ""))
            }
            if t == .integer || t == .real, a.date == nil, let v = n.value {
                rows.append((String(localized: "Value"), v))
            }
        }
        if n.kind == .comment || n.kind == .processingInstruction, let v = n.value {
            rows.append((String(localized: "Length"), String(localized: "\(v.count) characters")))
        }
        rows.append((String(localized: "Line in file"), "\(n.line)"))
        return rows
    }
}
