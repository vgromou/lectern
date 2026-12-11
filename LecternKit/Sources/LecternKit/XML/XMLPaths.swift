import Foundation

/// Path notations for XML and property lists (port of `stepTxt`, `pieces`, `fmtPath`).
public enum XMLPathFormat: String, Sendable, CaseIterable, Codable {
    case xpath, xpathIndexed, css, plistBuddy, keyPath, swift

    public static let xmlFormats: [XMLPathFormat] = [.xpath, .xpathIndexed, .css]
    public static let plistFormats: [XMLPathFormat] = [.plistBuddy, .keyPath, .swift]

    func text(_ step: XMLPathStep) -> String {
        let key: String
        switch step {
        case .plist(let seg): key = seg.description
        case .attribute(let a): key = "@" + a
        case .node(let base, _, _, _): key = base
        }
        switch self {
        case .plistBuddy:
            return ":" + key.replacingOccurrences(of: ":", with: "\\:")
        case .keyPath:
            return "." + key
        case .swift:
            if case .plist(.index(let i)) = step { return "[\(i)]" }
            return "[\"" + key + "\"]"
        case .css:
            switch step {
            case .attribute(let a): return "[" + Self.replacingFirstColon(a) + "]"
            case .node(let base, let index, let multiple, let isElement):
                guard isElement else { return "" }
                return " > " + Self.replacingFirstColon(base) + (multiple ? ":nth-of-type(\(index))" : "")
            case .plist: return " > " + key
            }
        case .xpath, .xpathIndexed:
            switch step {
            case .node(let base, let index, let multiple, _):
                return "/" + base + (multiple || self == .xpathIndexed ? "[\(index)]" : "")
            default:
                return "/" + key
            }
        }
    }

    static func replacingFirstColon(_ s: String) -> String {
        guard let r = s.range(of: ":") else { return s }
        return s.replacingCharacters(in: r, with: "|")
    }

    public func pieces(_ path: [XMLPathStep]) -> [String] {
        var out = path.map { text($0) }
        if self == .css, !out.isEmpty, out[0].hasPrefix(" > ") { out[0] = String(out[0].dropFirst(3)) }
        if self == .keyPath, !out.isEmpty { out[0] = String(out[0].dropFirst()) }
        return out
    }

    public func format(_ path: [XMLPathStep]) -> String {
        let s = pieces(path).joined()
        if !s.isEmpty { return s }
        switch self {
        case .plistBuddy: return ":"
        case .css: return ":root"
        case .keyPath, .swift: return ""
        case .xpath, .xpathIndexed: return "/"
        }
    }
}

public enum XMLPathQuery {
    /// Resolves a `/a/b[2]/@id` XPath-like query, or `:a:0:b` in plist mode. Returns nil for the root or no match.
    public static func resolve(_ q: String, in tree: XMLTree) -> Int? {
        var n = tree.root
        if tree.mode == .plist {
            guard q.hasPrefix(":") else { return nil }
            let segs = splitUnescaped(String(q.dropFirst()))
            guard !segs.isEmpty else { return nil }
            for s in segs {
                guard let k = tree.children(n).first(where: { tree.node($0).name == s }) else { return nil }
                n = k
            }
            return n
        }
        let segs = q.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !segs.isEmpty else { return nil }
        for s in segs {
            guard tree.node(n).isContainer, let (name, idx) = parseStep(s) else { return nil }
            let kids = tree.children(n)
            let candidates: [Int]
            if name.hasPrefix("@") {
                let a = String(name.dropFirst())
                candidates = kids.filter { tree.node($0).kind == .attribute && tree.node($0).name == a }
            } else if name == "text()" {
                if tree.node(n).value != nil && !tree.node(n).isEmpty { return n }
                candidates = kids.filter { tree.node($0).kind == .text || tree.node($0).kind == .cdata }
            } else if name == "comment()" {
                candidates = kids.filter { tree.node($0).kind == .comment }
            } else {
                candidates = kids.filter { tree.node($0).kind == .element && tree.node($0).name == name }
            }
            guard idx >= 1, idx <= candidates.count else { return nil }
            n = candidates[idx - 1]
        }
        return n == tree.root ? nil : n
    }

    /// `name` or `name[3]`; names can't contain brackets, `@` (except leading) or spaces.
    static func parseStep(_ s: String) -> (String, Int)? {
        var name = s
        var idx = 1
        if s.hasSuffix("]"), let open = s.lastIndex(of: "[") {
            let digits = s[s.index(after: open)..<s.index(before: s.endIndex)]
            guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let v = Int(digits) else { return nil }
            idx = v
            name = String(s[..<open])
        }
        if name == "text()" || name == "comment()" { return (name, idx) }
        let body = name.hasPrefix("@") ? String(name.dropFirst()) : name
        guard !body.isEmpty, !body.contains(where: { $0 == "[" || $0 == "]" || $0 == "@" || $0.isWhitespace }) else { return nil }
        return (name, idx)
    }

    /// Splits on `:` not preceded by a backslash and unescapes `\:`.
    static func splitUnescaped(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var prevBackslash = false
        for ch in s {
            if ch == ":" && !prevBackslash {
                if !cur.isEmpty { out.append(cur) }
                cur = ""
            } else {
                cur.append(ch)
            }
            prevBackslash = ch == "\\"
        }
        if !cur.isEmpty { out.append(cur) }
        return out.map { $0.replacingOccurrences(of: "\\:", with: ":") }
    }
}
