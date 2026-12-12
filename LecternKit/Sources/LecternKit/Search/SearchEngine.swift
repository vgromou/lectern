import Foundation

public enum SearchScope: String, Sendable, CaseIterable, Codable {
    /// Keys/names and values.
    case all
    /// Keys (JSON, plist) or element and attribute names (XML).
    case keys
    case values
}

public enum SearchField: Sendable, Hashable { case key, value }

/// A match inside a tree row.
public struct TreeHit: Sendable, Hashable {
    public var node: Int
    public var field: SearchField
    /// Range in the displayed text, in UTF-16 units.
    public var range: NSRange
}

/// A match in source text (text view, raw view of a broken file).
public struct TextHit: Sendable, Hashable {
    /// Range in the whole text, in UTF-16 units.
    public var range: NSRange
    /// 1-based line.
    public var line: Int
}

/// Case-insensitive search, at least two characters, non-overlapping matches in document order.
public enum SearchEngine {
    public static let minimumLength = 2

    /// The query searches by path rather than text (`$…` for JSON, `/…` for XML, `:…` for plists).
    public static func isPathQuery(_ q: String, pathPrefixes: [Character]) -> Bool {
        guard let f = q.first else { return false }
        return pathPrefixes.contains(f)
    }

    /// All matches of `query` in `text`.
    public static func ranges(of query: String, in text: String) -> [NSRange] {
        guard query.count >= 1, !text.isEmpty else { return [] }
        let ns = text as NSString
        var out: [NSRange] = []
        var from = 0
        while from < ns.length {
            let r = ns.range(of: query, options: [.caseInsensitive], range: NSRange(location: from, length: ns.length - from))
            if r.location == NSNotFound { break }
            out.append(r)
            from = r.location + max(1, r.length)
        }
        return out
    }

    // MARK: JSON

    public static func search(_ doc: JSONDocument, query: String, scope: SearchScope, sortedKeys: Bool = false) -> [TreeHit] {
        guard query.count >= minimumLength, !isPathQuery(query, pathPrefixes: ["$"]), let root = doc.root else { return [] }
        var hits: [TreeHit] = []
        var stack = [root]
        var visited = 0
        while let id = stack.popLast() {
            visited += 1
            if visited & 0x3FFF == 0, Task.isCancelled { return [] }
            if doc.parent(id) != nil {
                if scope != .values, doc.kind(doc.parent(id)!) == .object {
                    for r in ranges(of: query, in: doc.keyText(id)) { hits.append(TreeHit(node: id, field: .key, range: r)) }
                }
                if scope != .keys, !doc.isContainer(id) {
                    for r in ranges(of: query, in: doc.displayValue(id)) { hits.append(TreeHit(node: id, field: .value, range: r)) }
                }
            }
            if doc.isContainer(id) {
                var kids = doc.children(id)
                if sortedKeys, doc.kind(id) == .object { kids = JSONSorting.sortedKeys(doc, kids) }
                stack.append(contentsOf: kids.reversed())
            }
        }
        return hits
    }

    // MARK: XML

    public static func search(_ tree: XMLTree, query: String, scope: SearchScope, hideComments: Bool = false) -> [TreeHit] {
        let prefixes: [Character] = tree.mode == .plist ? ["/", ":"] : ["/"]
        guard query.count >= minimumLength, !isPathQuery(query, pathPrefixes: prefixes) else { return [] }
        var hits: [TreeHit] = []
        var stack = [tree.root]
        var visited = 0
        while let id = stack.popLast() {
            visited += 1
            if visited & 0x3FFF == 0, Task.isCancelled { return [] }
            let n = tree.node(id)
            if hideComments, n.kind == .comment { continue }
            if n.parent >= 0 {
                var name = ""
                if n.kind == .element || n.kind == .attribute {
                    if case .plist(.index) = n.step { name = "" } else { name = n.name }
                }
                if !name.isEmpty, scope != .values {
                    for r in ranges(of: query, in: name) { hits.append(TreeHit(node: id, field: .key, range: r)) }
                }
                let disp = tree.displayValue(id)
                if !disp.isEmpty, scope != .keys {
                    for r in ranges(of: query, in: disp) { hits.append(TreeHit(node: id, field: .value, range: r)) }
                }
            }
            if n.isContainer { stack.append(contentsOf: n.children.reversed()) }
        }
        return hits
    }

    // MARK: Text

    /// Matches in source text, limited to the token classes the scope allows.
    public static func search(text: String, tokens: [SyntaxToken], query: String, scope: SearchScope, keyKinds: Set<SyntaxKind>, valueKinds: Set<SyntaxKind>) -> [TextHit] {
        guard query.count >= minimumLength else { return [] }
        let all = ranges(of: query, in: text)
        guard !all.isEmpty else { return [] }
        let utf16 = Array(text.utf16)
        // Line of a UTF-16 offset.
        var lineStarts16: [Int] = [0]
        for (i, u) in utf16.enumerated() where u == 0x0A { lineStarts16.append(i + 1) }
        func line(of off: Int) -> Int {
            var lo = 0, hi = lineStarts16.count - 1
            while lo < hi { let m = (lo + hi + 1) >> 1; if lineStarts16[m] <= off { lo = m } else { hi = m - 1 } }
            return lo + 1
        }
        if scope == .all {
            return all.map { TextHit(range: $0, line: line(of: $0.location)) }
        }
        let wanted = scope == .keys ? keyKinds : valueKinds
        var out: [TextHit] = []
        var t = 0
        for r in all {
            while t < tokens.count, NSMaxRange(tokens[t].range) <= r.location { t += 1 }
            var k = t
            var ok = false
            while k < tokens.count, tokens[k].range.location < NSMaxRange(r) {
                if wanted.contains(tokens[k].kind), NSLocationInRange(r.location, tokens[k].range) { ok = true; break }
                k += 1
            }
            if ok { out.append(TextHit(range: r, line: line(of: r.location))) }
        }
        return out
    }

    /// Ancestors that must be expanded to show every hit (the root excluded).
    public static func ancestorsToExpand(_ hits: [TreeHit], parent: (Int) -> Int?) -> Set<Int> {
        var out = Set<Int>()
        for h in hits {
            var p = parent(h.node)
            while let id = p, let pp = parent(id) {
                if !out.insert(id).inserted { break }
                p = pp
            }
        }
        return out
    }
}
