import Foundation

/// The pretty XML shown in the Text view, honouring folds (shared with the tree). Line numbers are those
/// of the fully expanded text, so a folded element skips as many numbers as it hides.
nonisolated public struct XMLTextModel: Sendable {
    public var text = ""
    /// Display line → line number of the fully expanded text.
    public var lineNumbers: [Int] = []
    /// Display line → node on it (the root for the declaration and doctype lines).
    public var lineNode: [Int] = []
    /// Node → display line where it starts.
    public var nodeLine: [Int: Int] = [:]
    /// Display line → collapsed? for lines that open an element with children.
    public var folds: [Int: Bool] = [:]
    /// Display lines in italic grey (the "N nodes" note after a folded element) as UTF-16 ranges.
    public var notes: [NSRange] = []
    public var tokens: [SyntaxToken] = []

    static func children(_ tree: XMLTree, _ id: Int, hideComments: Bool) -> [Int] {
        tree.children(id).filter { tree.node($0).kind != .attribute && !(hideComments && tree.node($0).kind == .comment) }
    }

    /// Lines a node takes when everything is expanded.
    static func size(_ tree: XMLTree, _ id: Int, hideComments: Bool, cache: inout [Int: Int]) -> Int {
        if let s = cache[id] { return s }
        let n = tree.node(id)
        var s = 1
        if n.kind == .element, n.value == nil, !n.isEmpty {
            s = 2
            for k in children(tree, id, hideComments: hideComments) { s += size(tree, k, hideComments: hideComments, cache: &cache) }
        }
        cache[id] = s
        return s
    }

    public static func build(_ tree: XMLTree, expanded: Set<Int>, hideComments: Bool, nodesWord: (Int) -> String) -> XMLTextModel {
        var m = XMLTextModel()
        guard tree.isParsed, tree.mode == .xml else { return m }
        var out = ""
        var utf16 = 0
        var num = 1
        var cache: [Int: Int] = [:]

        func emit(_ s: String, node: Int, note: String? = nil) {
            m.lineNumbers.append(num)
            m.lineNode.append(node)
            out += s
            utf16 += s.utf16.count
            if let note {
                let t = "   " + note
                m.notes.append(NSRange(location: utf16, length: t.utf16.count))
                out += t
                utf16 += t.utf16.count
            }
            out += "\n"
            utf16 += 1
        }
        func openTag(_ id: Int) -> String {
            var s = "<" + tree.node(id).name
            for a in tree.children(id) where tree.node(a).kind == .attribute {
                s += " " + tree.node(a).name + "=\"" + XMLSerializer.escape(tree.node(a).value ?? "", attribute: true) + "\""
            }
            return s
        }

        if let d = tree.declaration {
            var decl = "<?xml"
            if let v = d.version { decl += " version=\"\(v)\"" }
            if let e = d.encoding { decl += " encoding=\"\(e)\"" }
            if let s = d.standalone { decl += " standalone=\"\(s)\"" }
            emit(decl + "?>", node: tree.root)
            num += 1
        }
        if !tree.doctype.isEmpty {
            emit(XMLTree.collapseWhitespace(tree.doctype), node: tree.root)
            num += 1
        }

        func node(_ id: Int, _ indent: Int) {
            let pad = String(repeating: "  ", count: indent)
            let n = tree.node(id)
            m.nodeLine[id] = m.lineNumbers.count
            switch n.kind {
            case .element:
                let name = n.name
                if n.isEmpty {
                    emit(pad + openTag(id) + "/>", node: id)
                    num += 1
                } else if let v = n.value {
                    let body = n.isCDATA ? "<![CDATA[" + v + "]]>" : XMLSerializer.escape(v)
                    emit(pad + openTag(id) + ">" + body + "</" + name + ">", node: id)
                    num += 1
                } else {
                    let kids = children(tree, id, hideComments: hideComments)
                    if kids.isEmpty {
                        emit(pad + openTag(id) + "></" + name + ">", node: id)
                        num += 1
                    } else if !expanded.contains(id) {
                        m.folds[m.lineNumbers.count] = true
                        emit(pad + openTag(id) + ">…</" + name + ">", node: id, note: nodesWord(kids.count))
                        num += size(tree, id, hideComments: hideComments, cache: &cache)
                    } else {
                        m.folds[m.lineNumbers.count] = false
                        emit(pad + openTag(id) + ">", node: id)
                        num += 1
                        for k in kids { node(k, indent + 1) }
                        emit(pad + "</" + name + ">", node: id)
                        num += 1
                    }
                }
            case .text:
                emit(pad + XMLSerializer.escape(n.value ?? ""), node: id)
                num += 1
            case .cdata:
                emit(pad + "<![CDATA[" + (n.value ?? "") + "]]>", node: id)
                num += 1
            case .comment:
                emit(pad + "<!-- " + (n.value ?? "") + " -->", node: id)
                num += 1
            case .processingInstruction:
                emit(pad + "<?" + n.name + ((n.value ?? "").isEmpty ? "" : " " + n.value!) + "?>", node: id)
                num += 1
            case .attribute, .document:
                break
            }
        }
        for k in children(tree, tree.root, hideComments: hideComments) { node(k, 0) }
        m.text = out
        // The "N nodes" notes read as comments (grey italic), not as text.
        var toks = XMLLexer.tokens(out)
        if !m.notes.isEmpty {
            var i = 0
            toks = toks.filter { t in
                while i < m.notes.count, NSMaxRange(m.notes[i]) <= t.range.location { i += 1 }
                return !(i < m.notes.count && NSIntersectionRange(m.notes[i], t.range).length > 0)
            }
            toks += m.notes.map { SyntaxToken(kind: .comment, range: $0) }
            toks.sort { $0.range.location < $1.range.location }
        }
        m.tokens = toks
        return m
    }
}
