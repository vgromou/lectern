import Foundation

/// The formatted JSON text shown in the Text view, honouring folds (shared with the tree)
/// and keeping the line numbers of the fully expanded text.
nonisolated public struct JSONTextModel: Sendable {
    public var text = ""
    /// Display line → line number of the fully expanded text.
    public var lineNumbers: [Int] = []
    /// Display line → node that starts (or closes) on it.
    public var lineNode: [Int] = []
    /// Node → display line where it starts.
    public var nodeLine: [Int: Int] = [:]
    /// Display line → collapsed? for lines that open a non-empty container.
    public var folds: [Int: Bool] = [:]
    public var tokens: [SyntaxToken] = []

    /// Lines each node takes when everything is expanded.
    public static func fullLineCounts(_ doc: JSONDocument) -> [Int32] {
        var full = [Int32](repeating: 1, count: doc.nodeCount)
        var id = doc.nodeCount - 1
        while id >= 0 {
            let n = doc.nodes[id]
            if n.kind.isContainer && n.childCount > 0 {
                var sum: Int32 = 2
                for i in 0..<Int(n.childCount) { sum += full[doc.child(id, at: i)] }
                full[id] = sum
            }
            id -= 1
        }
        return full
    }

    public static func build(_ doc: JSONDocument, expanded: Set<Int>, sortKeys: Bool, full: [Int32]) -> JSONTextModel {
        var m = JSONTextModel()
        guard let root = doc.root else { return m }
        var out = ""
        out.reserveCapacity(min(doc.bytes.count * 2, 64_000_000))
        var fileLine = 1

        func kids(_ id: Int) -> [Int] {
            let k = doc.children(id)
            return sortKeys && doc.kind(id) == .object ? JSONSorting.sortedKeys(doc, k) : k
        }
        func keyPrefix(_ id: Int) -> String {
            guard let p = doc.parent(id), doc.kind(p) == .object else { return "" }
            let n = doc.nodes[id]
            return JSONString.quote(JSONString.decode(doc.bytes, Int(n.keyStart)..<Int(n.keyEnd))) + ": "
        }
        func scalar(_ id: Int) -> String {
            switch doc.kind(id) {
            case .string: JSONString.quote(doc.stringValue(id))
            default: doc.rawValue(id)
            }
        }
        func emit(_ s: String, node: Int) {
            m.lineNumbers.append(fileLine)
            m.lineNode.append(node)
            out += s
            out += "\n"
        }

        struct Frame { var id: Int; var kids: [Int]; var next: Int; var indent: Int; var comma: Bool }
        var stack: [Frame] = []

        // Emits the first line of a node; returns a frame when the node opens an expanded container.
        func open(_ id: Int, indent: Int, comma: Bool) -> Frame? {
            let pad = String(repeating: "  ", count: indent)
            let prefix = pad + keyPrefix(id)
            let n = doc.nodes[id]
            let line = m.lineNumbers.count
            m.nodeLine[id] = line
            if n.kind.isContainer {
                let (o, c) = n.kind == .object ? ("{", "}") : ("[", "]")
                if n.childCount == 0 {
                    emit(prefix + o + c + (comma ? "," : ""), node: id)
                    fileLine += 1
                    return nil
                }
                if expanded.contains(id) || id == root {
                    m.folds[line] = false
                    emit(prefix + o, node: id)
                    fileLine += 1
                    return Frame(id: id, kids: kids(id), next: 0, indent: indent, comma: comma)
                }
                m.folds[line] = true
                emit(prefix + o + " … " + c + (comma ? "," : ""), node: id)
                fileLine += Int(full[id])
                return nil
            }
            emit(prefix + scalar(id) + (comma ? "," : ""), node: id)
            fileLine += 1
            return nil
        }

        if let f = open(root, indent: 0, comma: false) { stack.append(f) }
        while !stack.isEmpty {
            let top = stack.count - 1
            if stack[top].next < stack[top].kids.count {
                let k = stack[top].kids[stack[top].next]
                stack[top].next += 1
                let comma = stack[top].next < stack[top].kids.count
                if let f = open(k, indent: stack[top].indent + 1, comma: comma) { stack.append(f) }
            } else {
                let f = stack.removeLast()
                let c = doc.kind(f.id) == .object ? "}" : "]"
                emit(String(repeating: "  ", count: f.indent) + c + (f.comma ? "," : ""), node: f.id)
                fileLine += 1
            }
        }
        m.text = out
        m.tokens = JSONLexer.tokens(out)
        return m
    }
}
