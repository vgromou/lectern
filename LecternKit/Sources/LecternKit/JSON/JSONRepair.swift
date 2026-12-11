import Foundation

/// Fixes only unambiguous problems: missing commas, trailing commas and brackets left open at the end.
/// The result is verified with a strict parse. Port of `repairJSON` from the JSON mockup.
public enum JSONRepair {

    public enum ChangeKind: Sendable, Hashable {
        /// A comma was added after the given token.
        case addedComma(after: String)
        /// A trailing comma before `}` or `]` was removed.
        case removedComma(before: String)
        /// A comma at the very end (inside an unclosed bracket) was removed.
        case removedTrailingComma
        /// A closing bracket was added at the end.
        case addedClosingBracket(String)

        public var englishText: String {
            switch self {
            case .addedComma(let t): "Added a comma after \(t)"
            case .removedComma(let c): "Removed the extra comma before “\(c)”"
            case .removedTrailingComma: "Removed the extra comma at the end"
            case .addedClosingBracket(let c): "Added the closing “\(c)”"
            }
        }
    }

    public struct Change: Sendable, Hashable {
        public var line: Int
        public var kind: ChangeKind
    }

    public struct Result: Sendable {
        public var text: String
        public var changes: [Change]
    }

    public static func repair(_ src: String) -> Result? {
        let b = Array(src.utf8)
        let toks = JSONErrorScanner.tokenize(b, 0..<b.count)
        for t in toks {
            switch t.kind {
            case .comment, .sq, .other, .str(closed: false): return nil
            default: break
            }
        }
        // Line of each token.
        var lineOf: [Int] = []
        lineOf.reserveCapacity(toks.count)
        var line = 1
        for t in toks {
            lineOf.append(line)
            for k in t.start..<t.end where b[k] == 0x0A { line += 1 }
        }

        func text(_ t: JSONErrorScanner.Token) -> String { b.string(t.start..<t.end) }
        func short(_ s: String) -> String { s.count > 18 ? String(s.prefix(17)) + "…" : s }
        func isEnd(_ t: JSONErrorScanner.Token?) -> Bool {
            guard let t else { return false }
            switch t.kind {
            case .str, .value: return true
            case .punct(let p): return p == 0x7D || p == 0x5D
            default: return false
            }
        }

        var insertAt: [Int] = []
        var deleted = Set<Int>()
        var changes: [Change] = []
        var stack: [UInt8] = []
        var prev: Int? = nil

        for (i, t) in toks.enumerated() {
            if t.kind == .ws { continue }
            let startsValue: Bool
            switch t.kind {
            case .str, .value: startsValue = true
            case .punct(let p): startsValue = p == 0x7B || p == 0x5B
            default: startsValue = false
            }
            if startsValue, let p = prev, isEnd(toks[p]), !stack.isEmpty {
                insertAt.append(toks[p].end)
                changes.append(Change(line: lineOf[p], kind: .addedComma(after: short(text(toks[p])))))
            }
            if case .punct(let c) = t.kind, c == 0x7D || c == 0x5D {
                if let p = prev, toks[p].kind == .punct(0x2C) {
                    deleted.insert(p)
                    changes.append(Change(line: lineOf[p], kind: .removedComma(before: c == 0x7D ? "}" : "]")))
                }
                if stack.popLast() != c { return nil }
            }
            if t.kind == .punct(0x7B) { stack.append(0x7D) } else if t.kind == .punct(0x5B) { stack.append(0x5D) }
            prev = i
        }
        if !stack.isEmpty, let p = prev, toks[p].kind == .punct(0x2C) {
            deleted.insert(p)
            changes.append(Change(line: lineOf[p], kind: .removedTrailingComma))
        }

        var out = [UInt8]()
        out.reserveCapacity(b.count + 16)
        insertAt.sort()
        var ip = 0
        for (i, t) in toks.enumerated() {
            while ip < insertAt.count, insertAt[ip] <= t.start { out.append(0x2C); ip += 1 }
            if !deleted.contains(i) { out.append(contentsOf: b[t.start..<t.end]) }
        }
        while ip < insertAt.count { out.append(0x2C); ip += 1 }

        if !stack.isEmpty {
            while let last = out.last, last == 0x20 || last == 0x0A || last == 0x09 || last == 0x0D { out.removeLast() }
            var ln = out.reduce(1) { $1 == 0x0A ? $0 + 1 : $0 }
            let closers = Array(stack.reversed())
            for (i, c) in closers.enumerated() {
                out.append(0x0A)
                out.append(contentsOf: Array(repeating: 0x20, count: 2 * (closers.count - 1 - i)))
                out.append(c)
                ln += 1
                changes.append(Change(line: ln, kind: .addedClosingBracket(c == 0x7D ? "}" : "]")))
            }
            out.append(0x0A)
        }
        if changes.isEmpty { return nil }
        guard JSONParser.parse(bytes: out, mode: .json).isParsed else { return nil }
        let sorted = changes.enumerated().sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }.map(\.element)
        return Result(text: String(decoding: out, as: UTF8.self), changes: sorted)
    }
}
