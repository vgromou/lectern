import Foundation

/// Serialises XML nodes for copying (port of `fmtXML`) and converts property lists to JSON (`plistJSON`).
public enum XMLSerializer {

    public static func escape(_ s: String, attribute: Bool = false) -> String {
        var out = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        if attribute { out = out.replacingOccurrences(of: "\"", with: "&quot;") }
        return out
    }

    /// Text of a node for copying: values for attributes/text, markup for elements, the whole document for the root.
    public static func format(_ tree: XMLTree, node id: Int, minified: Bool = false) -> String {
        let n = tree.node(id)
        switch n.kind {
        case .document:
            let kids = tree.rawDocument.children.filter { $0.kind != .text }
            let body = kids.map { format(raw: $0, indent: 0, minified: minified) }.joined(separator: minified ? "" : "\n")
            var head: [String] = []
            if let d = tree.declaration {
                var decl = "<?xml"
                if let v = d.version { decl += " version=\"\(v)\"" }
                if let e = d.encoding { decl += " encoding=\"\(e)\"" }
                if let s = d.standalone { decl += " standalone=\"\(s)\"" }
                head.append(decl + "?>")
            }
            if !tree.doctype.isEmpty { head.append(XMLTree.collapseWhitespace(tree.doctype)) }
            return (head + [body]).filter { !$0.isEmpty }.joined(separator: minified ? "" : "\n")
        case .element:
            if let raw = tree.rawElement(id) { return format(raw: raw, indent: 0, minified: minified) }
            return ""
        case .attribute, .text:
            return n.value ?? ""
        case .cdata:
            return "<![CDATA[" + (n.value ?? "") + "]]>"
        case .comment:
            return "<!-- " + (n.value ?? "") + " -->"
        case .processingInstruction:
            return "<?" + n.name + ((n.value ?? "").isEmpty ? "" : " " + n.value!) + "?>"
        }
    }

    static func format(raw n: XMLRawNode, indent: Int, minified: Bool) -> String {
        let p = minified ? "" : String(repeating: "  ", count: indent)
        let nl = minified ? "" : "\n"
        switch n.kind {
        case .document:
            return n.children.filter { $0.kind != .text }.map { format(raw: $0, indent: 0, minified: minified) }.joined(separator: nl)
        case .attribute, .text: return n.value
        case .cdata: return "<![CDATA[" + n.value + "]]>"
        case .comment: return p + "<!-- " + n.value + " -->"
        case .processingInstruction: return p + "<?" + n.name + (n.value.isEmpty ? "" : " " + n.value) + "?>"
        case .element:
            let open = "<" + n.name + n.attributes.map { " " + $0.name + "=\"" + escape($0.value, attribute: true) + "\"" }.joined()
            let content = n.children.filter { !($0.kind == .text && XMLTree.isBlank($0.value)) }
            let simple = content.allSatisfy { $0.kind == .text || $0.kind == .cdata }
            if simple {
                if content.isEmpty { return p + open + "/>" }
                let hasCDATA = content.contains { $0.kind == .cdata }
                var text = content.map(\.value).joined()
                if !hasCDATA { text = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                return p + open + ">" + (hasCDATA ? "<![CDATA[" + text + "]]>" : escape(text)) + "</" + n.name + ">"
            }
            let inner = content.map { k -> String in
                if k.kind == .text { return (minified ? "" : String(repeating: "  ", count: indent + 1)) + escape(XMLTree.collapseWhitespace(k.value)) }
                return format(raw: k, indent: indent + 1, minified: minified)
            }.joined(separator: nl)
            return p + open + ">" + nl + inner + nl + p + "</" + n.name + ">"
        }
    }

    // MARK: Plist → JSON

    /// JSON for a plist node (or the whole plist for the root), two-space indent, keys in file order.
    public static func plistJSON(_ tree: XMLTree, node id: Int) -> String {
        var out = ""
        if id == tree.root {
            writePlist(tree, id, type: tree.plistRootType ?? .dict, indent: 0, into: &out)
        } else {
            writePlist(tree, id, type: tree.node(id).plistType ?? .string, indent: 0, into: &out)
        }
        return out
    }

    static func writePlist(_ tree: XMLTree, _ id: Int, type: PlistType, indent: Int, into out: inout String) {
        let n = tree.node(id)
        switch type {
        case .dict, .array:
            let kids = n.children
            let isDict = type == .dict
            if kids.isEmpty { out += isDict ? "{}" : "[]"; return }
            out += isDict ? "{\n" : "[\n"
            for (i, k) in kids.enumerated() {
                out += String(repeating: "  ", count: indent + 1)
                if isDict { out += JSONString.quote(tree.node(k).name) + ": " }
                writePlist(tree, k, type: tree.node(k).plistType ?? .string, indent: indent + 1, into: &out)
                if i < kids.count - 1 { out += "," }
                out += "\n"
            }
            out += String(repeating: "  ", count: indent) + (isDict ? "}" : "]")
        case .integer, .real:
            let t = (n.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if type == .integer, Int64(t) != nil || NumberText.isUnsafeInteger(t) {
                out += t.hasPrefix("+") ? String(t.dropFirst()) : t
            } else if let d = Double(t), d.isFinite {
                out += d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
            } else {
                out += "null"
            }
        case .true: out += "true"
        case .false: out += "false"
        default: out += JSONString.quote(n.value ?? "")
        }
    }
}
