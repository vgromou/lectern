import Foundation

/// Lenient line-based lexer for highlighting YAML source, broken files included. Keys, strings, numbers,
/// `true`/`false`/`null`, comments, anchors, aliases, tags, indicators and block scalars get their own colours.
public enum YAMLLexer {

    public static func tokens(_ text: String) -> [SyntaxToken] {
        tokens(bytes: Array(text.utf8))
    }

    public static func tokens(bytes b: [UInt8]) -> [SyntaxToken] {
        let n = b.count
        var list: [(SyntaxKind, Range<Int>)] = []
        list.reserveCapacity(n / 8)
        var i = 0
        /// Inside a block scalar: content lines are indented more than this. −2 when outside.
        var blockParent = -2
        var flowDepth = 0
        /// A quoted scalar that goes on over lines.
        var openQuote: UInt8 = 0

        func isBreak(_ c: UInt8) -> Bool { c == 0x0A || c == 0x0D }
        func isWS(_ k: Int) -> Bool { k >= n || b[k] == 0x20 || b[k] == 0x09 || isBreak(b[k]) }
        func isFlow(_ c: UInt8) -> Bool { c == 0x2C || c == 0x5B || c == 0x5D || c == 0x7B || c == 0x7D }
        func lineEnd(_ k: Int) -> Int {
            var j = k
            while j < n, !isBreak(b[j]) { j += 1 }
            return j
        }
        /// End of a quoted scalar opened at `s` (after the closing quote), or nil when it doesn't close on this line.
        func quoteEnd(_ s: Int, _ q: UInt8, from: Int, _ le: Int) -> Int? {
            var j = from
            while j < le {
                if q == 0x22, b[j] == 0x5C { j += 2; continue }
                if b[j] == q {
                    if q == 0x27, j + 1 < le, b[j + 1] == 0x27 { j += 2; continue }
                    return j + 1
                }
                j += 1
            }
            return nil
        }
        func followedByColon(_ k: Int, _ le: Int) -> Bool {
            var j = k
            while j < le, b[j] == 0x20 || b[j] == 0x09 { j += 1 }
            return j < le && b[j] == 0x3A && (isWS(j + 1) || (flowDepth > 0 && j + 1 < n && isFlow(b[j + 1])))
        }

        while i < n {
            let ls = i
            let le = lineEnd(i)
            var j = ls
            while j < le, b[j] == 0x20 { j += 1 }
            let indent = j - ls
            defer {
                i = le
                if i < n, b[i] == 0x0D { i += 1 }
                if i < n, b[i] == 0x0A { i += 1 }
            }
            if blockParent > -2 {
                if j >= le { continue }
                if indent > blockParent {
                    list.append((.string, j..<le))
                    continue
                }
                blockParent = -2
            }
            if openQuote != 0 {
                if let e = quoteEnd(ls, openQuote, from: ls, le) {
                    list.append((.string, ls..<e))
                    openQuote = 0
                    j = e
                } else {
                    if le > ls { list.append((.string, ls..<le)) }
                    continue
                }
            }
            if j == ls, j + 2 < n, (b[j] == 0x2D || b[j] == 0x2E), b[j + 1] == b[j], b[j + 2] == b[j], isWS(j + 3) {
                list.append((.punctuation, j..<j + 3))
                j += 3
            } else if j == ls, j < le, b[j] == 0x25 {
                list.append((.declaration, j..<le))
                continue
            }
            /// Column of the key or `-` that owns a block scalar starting on this line.
            var entryColumn = indent
            /// The next plain scalar has a `!!str` (or other) tag: colour it as a string.
            var tagged = false
            while j < le {
                let c = b[j]
                if c == 0x20 || c == 0x09 { j += 1; continue }
                if c == 0x23, j == ls || b[j - 1] == 0x20 || b[j - 1] == 0x09 {
                    list.append((.comment, j..<le))
                    break
                }
                if (c == 0x2D || c == 0x3F) && isWS(j + 1) && flowDepth == 0 {
                    list.append((.punctuation, j..<j + 1))
                    entryColumn = j - ls
                    j += 1
                    continue
                }
                if c == 0x3A, isWS(j + 1) || (flowDepth > 0 && j + 1 < n && isFlow(b[j + 1])) {
                    list.append((.punctuation, j..<j + 1))
                    j += 1
                    continue
                }
                if isFlow(c) {
                    if c == 0x5B || c == 0x7B { flowDepth += 1 }
                    if (c == 0x5D || c == 0x7D) && flowDepth > 0 { flowDepth -= 1 }
                    list.append((.punctuation, j..<j + 1))
                    j += 1
                    continue
                }
                if c == 0x26 || c == 0x2A || c == 0x21 {
                    let s = j
                    j += 1
                    if c == 0x21, j < le, b[j] == 0x3C {
                        while j < le, b[j] != 0x3E { j += 1 }
                        if j < le { j += 1 }
                    } else {
                        while j < le, !isWS(j), !isFlow(b[j]) { j += 1 }
                    }
                    list.append((c == 0x21 ? .declaration : .entity, s..<j))
                    if c == 0x21 { tagged = true }
                    continue
                }
                if (c == 0x7C || c == 0x3E) && flowDepth == 0 {
                    let s = j
                    j += 1
                    while j < le, b[j] == 0x2D || b[j] == 0x2B || (b[j] >= 0x31 && b[j] <= 0x39) { j += 1 }
                    list.append((.punctuation, s..<j))
                    blockParent = entryColumn
                    continue
                }
                if c == 0x22 || c == 0x27 {
                    let s = j
                    if let e = quoteEnd(s, c, from: s + 1, le) {
                        list.append((followedByColon(e, le) ? .key : .string, s..<e))
                        if followedByColon(e, le) { entryColumn = s - ls }
                        j = e
                    } else {
                        list.append((.string, s..<le))
                        openQuote = c
                        j = le
                    }
                    continue
                }
                // Plain scalar.
                let s = j
                while j < le {
                    let d = b[j]
                    if d == 0x3A, isWS(j + 1) || (flowDepth > 0 && j + 1 < n && isFlow(b[j + 1])) { break }
                    if d == 0x23, b[j - 1] == 0x20 || b[j - 1] == 0x09 { break }
                    if flowDepth > 0, isFlow(d) { break }
                    j += 1
                }
                var e = j
                while e > s, b[e - 1] == 0x20 || b[e - 1] == 0x09 { e -= 1 }
                guard e > s else { continue }
                defer { tagged = false }
                if j < le, b[j] == 0x3A {
                    list.append((.key, s..<e))
                    entryColumn = s - ls
                } else if tagged {
                    list.append((.string, s..<e))
                } else {
                    let v = b.string(s..<e)
                    let (kind, _) = YAMLParser.resolve(v, style: .plain, tag: nil)
                    switch kind {
                    case .number: list.append((.number, s..<e))
                    case .bool, .null: list.append((.literal, s..<e))
                    default: list.append((.string, s..<e))
                    }
                }
            }
        }
        var m = UTF16Mapper(bytes: b)
        return m.tokens(list)
    }
}
