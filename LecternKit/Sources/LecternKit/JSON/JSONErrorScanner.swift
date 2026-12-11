import Foundation

/// Token-level scanner that keeps going after an error, so every problem in a broken file is listed.
/// Port of `scanErrors` from the Quick Look mockup, extended for JSONC (comments, trailing commas).
public enum JSONErrorScanner {

    enum TK: Equatable {
        case ws, comment, str(closed: Bool), sq, value, punct(UInt8), other
    }

    struct Token {
        var kind: TK
        var start: Int
        var end: Int
    }

    static func tokenize(_ b: [UInt8], _ range: Range<Int>) -> [Token] {
        var toks: [Token] = []
        var i = range.lowerBound
        let end = range.upperBound
        func isDigit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }
        func isWord(_ c: UInt8) -> Bool { isDigit(c) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F }
        while i < end {
            let s = i
            let c = b[i]
            if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0B || c == 0x0C {
                while i < end, b[i] == 0x20 || b[i] == 0x09 || b[i] == 0x0A || b[i] == 0x0D || b[i] == 0x0B || b[i] == 0x0C { i += 1 }
                toks.append(Token(kind: .ws, start: s, end: i)); continue
            }
            if c == 0xEF, i + 2 < end, b[i + 1] == 0xBB, b[i + 2] == 0xBF {
                i += 3; toks.append(Token(kind: .ws, start: s, end: i)); continue
            }
            if c == 0x2F, i + 1 < end, b[i + 1] == 0x2F {
                while i < end, b[i] != 0x0A { i += 1 }
                toks.append(Token(kind: .comment, start: s, end: i)); continue
            }
            if c == 0x2F, i + 1 < end, b[i + 1] == 0x2A {
                var j = i + 2
                while j + 1 < end, !(b[j] == 0x2A && b[j + 1] == 0x2F) { j += 1 }
                if j + 1 < end {
                    i = j + 2; toks.append(Token(kind: .comment, start: s, end: i)); continue
                }
            }
            if c == 0x22 || c == 0x27 {
                i += 1
                var closed = false
                while i < end {
                    let d = b[i]
                    if d == 0x5C, i + 1 < end, b[i + 1] != 0x0A { i += 2; continue }
                    if d == 0x5C || d == 0x0A { break }
                    if d == c { i += 1; closed = true; break }
                    i += 1
                }
                toks.append(Token(kind: c == 0x22 ? .str(closed: closed) : .sq, start: s, end: i)); continue
            }
            if c == 0x2D || isDigit(c) {
                var j = i
                if b[j] == 0x2D { j += 1 }
                if j < end, isDigit(b[j]) {
                    while j < end, isDigit(b[j]) { j += 1 }
                    if j + 1 < end, b[j] == 0x2E, isDigit(b[j + 1]) {
                        j += 1
                        while j < end, isDigit(b[j]) { j += 1 }
                    }
                    if j < end, b[j] == 0x65 || b[j] == 0x45 {
                        var k = j + 1
                        if k < end, b[k] == 0x2B || b[k] == 0x2D { k += 1 }
                        if k < end, isDigit(b[k]) {
                            while k < end, isDigit(b[k]) { k += 1 }
                            j = k
                        }
                    }
                    i = j; toks.append(Token(kind: .value, start: s, end: i)); continue
                }
            }
            var literal = false
            for w in ["true", "false", "null"] {
                let u = Array(w.utf8)
                if i + u.count <= end, Array(b[i..<i + u.count]) == u, i + u.count == end || !isWord(b[i + u.count]) {
                    i += u.count; literal = true; break
                }
            }
            if literal { toks.append(Token(kind: .value, start: s, end: i)); continue }
            switch c {
            case 0x7B, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C:
                i += 1; toks.append(Token(kind: .punct(c), start: s, end: i)); continue
            default: break
            }
            if (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F {
                while i < end, isWord(b[i]) || b[i] == 0x2D { i += 1 }
            } else {
                // One Unicode scalar.
                i += c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4
                i = min(i, end)
            }
            toks.append(Token(kind: .other, start: s, end: i))
        }
        return toks
    }

    private enum State { case root, key, colon, value, comma, end }

    public static func scan(_ text: String, tolerant: Bool = false) -> [ParseIssue] {
        let b = Array(text.utf8)
        return scan(bytes: b, lines: LineIndex(bytes: b), range: 0..<b.count, tolerant: tolerant)
    }

    public static func scan(bytes b: [UInt8], lines: LineIndex, range: Range<Int>, tolerant: Bool) -> [ParseIssue] {
        let toks = tokenize(b, range)
        var out = IssueBuilder(bytes: b, lines: lines)
        func err(_ t: Token, _ kind: IssueKind) { out.add(kind, at: t.start, byteLength: max(1, t.end - t.start)) }

        struct Open { var token: Token; var close: UInt8 }
        var stack: [Open] = []
        var state: State = .root
        var lastComma: Token? = nil
        var done = false
        var prev: Token? = nil

        func afterValue() { state = stack.isEmpty ? .end : .comma }
        func isVal(_ t: Token) -> Bool {
            switch t.kind {
            case .str, .value, .sq, .other: true
            case .punct(let p): p == 0x7B || p == 0x5B
            default: false
            }
        }
        func value(_ t: Token) {
            switch t.kind {
            case .punct(0x7B): stack.append(Open(token: t, close: 0x7D)); state = .key; lastComma = nil; return
            case .punct(0x5B): stack.append(Open(token: t, close: 0x5D)); state = .value; lastComma = nil; return
            case .str(let closed): if !closed { err(t, .unclosedString) }
            case .sq: err(t, .needsDoubleQuotes)
            case .other: err(t, .unknownValue)
            default: break
            }
            afterValue()
        }

        for t in toks {
            if t.kind == .ws { continue }
            let before = prev
            prev = t
            if t.kind == .comment {
                if !tolerant { err(t, .commentsNotAllowed) }
                continue
            }
            if state == .end {
                if t.kind == .punct(0x7D) || t.kind == .punct(0x5D) { if !done { err(t, .extraBracket) } }
                else if !done { err(t, .contentAfterEnd) }
                done = true
                continue
            }
            let top = stack.last
            if case .punct(let p) = t.kind, p == 0x7D || p == 0x5D {
                guard let top else { err(t, .extraBracket); continue }
                if (state == .key || state == .value), let comma = lastComma {
                    if !tolerant { err(comma, .extraComma) }
                } else if state == .colon || (state == .value && top.close == 0x7D) {
                    err(t, .missingValue)
                }
                if p != top.close { err(t, .expectedBracket(top.close == 0x7D ? "}" : "]")) }
                stack.removeLast()
                lastComma = nil
                afterValue()
                continue
            }
            if t.kind == .punct(0x2C) {
                if state == .comma, let top {
                    lastComma = t
                    state = top.close == 0x7D ? .key : .value
                } else {
                    err(t, .extraComma)
                }
                continue
            }
            if t.kind == .punct(0x3A) {
                if state == .colon { state = .value } else { err(t, .extraColon) }
                continue
            }
            if state == .comma, isVal(t), let top {
                err(before ?? t, .missingComma)
                state = top.close == 0x7D ? .key : .value
            }
            if state == .key {
                switch t.kind {
                case .str(let closed):
                    if !closed { err(t, .unclosedString) }
                    state = .colon; lastComma = nil; continue
                case .sq:
                    err(t, .needsDoubleQuotes); state = .colon; lastComma = nil; continue
                case .other:
                    err(t, .unquotedKey); state = .colon; lastComma = nil; continue
                default:
                    err(t, .expectedKey); value(t); continue
                }
            }
            if state == .colon { err(t, .missingColon) }
            lastComma = nil
            value(t)
        }
        if state == .root, !toks.contains(where: { $0.kind != .ws && $0.kind != .comment }) {
            let at = range.isEmpty ? range.lowerBound : range.lowerBound
            out.add(.emptyDocument, at: at)
        }
        for o in stack { err(o.token, .unclosedBracket(o.close == 0x7D ? "{" : "[")) }
        return out.issues
    }
}
