import Foundation

/// Lexer for highlighting JSON source (port of `lex` from the JSON mockup). Strings followed by `:` are keys.
public enum JSONLexer {

    public static func tokens(_ text: String) -> [SyntaxToken] {
        tokens(bytes: Array(text.utf8))
    }

    public static func tokens(bytes b: [UInt8]) -> [SyntaxToken] {
        let raw = JSONErrorScanner.tokenize(b, 0..<b.count)
        var list: [(SyntaxKind, Range<Int>)] = []
        list.reserveCapacity(raw.count)
        for (idx, t) in raw.enumerated() {
            let kind: SyntaxKind
            switch t.kind {
            case .ws: continue
            case .comment: kind = .comment
            case .str, .sq:
                var isKey = false
                var j = idx + 1
                while j < raw.count {
                    if raw[j].kind == .ws || raw[j].kind == .comment { j += 1; continue }
                    isKey = raw[j].kind == .punct(0x3A)
                    break
                }
                kind = isKey ? .key : .string
            case .value:
                let c = b[t.start]
                kind = (c == 0x74 || c == 0x66 || c == 0x6E) ? .literal : .number
            case .punct: kind = .punctuation
            case .other:
                // An unclosed block comment is reported by the scanner as "/" followed by text; show it as a comment.
                if b[t.start] == 0x2F, t.start + 1 < b.count, b[t.start + 1] == 0x2A {
                    list.append((.comment, t.start..<b.count))
                    var m = UTF16Mapper(bytes: b)
                    return m.tokens(list)
                }
                kind = .invalid
            }
            list.append((kind, t.start..<t.end))
        }
        var m = UTF16Mapper(bytes: b)
        return m.tokens(list)
    }

    /// True when the source has `//` or `/* */` outside strings.
    public static func containsComments(_ b: [UInt8]) -> Bool {
        // Most files have neither `//` nor `/*` anywhere: say so without walking every byte.
        let anyPair = b.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            return [UInt8(0x2F), 0x2A].contains { second in
                [UInt8(0x2F), second].withUnsafeBytes { memmem(base, raw.count, $0.baseAddress, 2) != nil }
            }
        }
        guard anyPair else { return false }
        var i = 0
        let n = b.count
        var inString = false
        while i < n {
            let c = b[i]
            if inString {
                if c == 0x5C { i += 2; continue }
                if c == 0x22 || c == 0x0A { inString = false }
                i += 1
                continue
            }
            if c == 0x22 { inString = true }
            else if c == 0x2F, i + 1 < n, b[i + 1] == 0x2F || b[i + 1] == 0x2A { return true }
            i += 1
        }
        return false
    }
}
