import Foundation

/// Lexer for highlighting XML source (port of `lexXML` from the XML mockup).
public enum XMLLexer {

    public static func tokens(_ text: String) -> [SyntaxToken] {
        tokens(bytes: Array(text.utf8))
    }

    public static func tokens(bytes src: [UInt8]) -> [SyntaxToken] {
        var list: [(SyntaxKind, Range<Int>)] = []
        list.reserveCapacity(src.count / 6)
        let n = src.count
        var i = 0
        func push(_ k: SyntaxKind, _ s: Int, _ e: Int) { if e > s { list.append((k, s..<e)) } }
        func starts(_ s: StaticString, _ p: Int) -> Bool {
            let len = s.utf8CodeUnitCount
            guard p + len <= n else { return false }
            for k in 0..<len where src[p + k] != s.utf8Start[k] { return false }
            return true
        }
        func find(_ s: StaticString, _ from: Int) -> Int? { XMLSourceParser.findRange(s, in: src, from: from, to: n) }
        func nameLen(_ p: Int) -> Int {
            guard p < n, XMLSourceParser.isNameStart(src[p]) else { return 0 }
            var j = p + 1
            while j < n, XMLSourceParser.isNameChar(src[j]) { j += 1 }
            return j - p
        }
        while i < n {
            if starts("<!--", i) {
                let e = find("-->", i + 4).map { $0 + 3 } ?? n
                push(.comment, i, e); i = e; continue
            }
            if starts("<![CDATA[", i) {
                let close = find("]]>", i + 9)
                push(.punctuation, i, i + 9)
                push(.cdata, i + 9, close ?? n)
                if let c = close { push(.punctuation, c, c + 3); i = c + 3 } else { i = n }
                continue
            }
            if starts("<?", i) || starts("<!", i) {
                var e = i
                while e < n, src[e] != 0x3E { e += 1 }
                e = min(n, e + 1)
                push(starts("<?", i) ? .processingInstruction : .doctype, i, e); i = e; continue
            }
            if src[i] == 0x3C, i + 1 < n, src[i + 1] == 0x2F || XMLSourceParser.isNameStart(src[i + 1]) {
                let close = src[i + 1] == 0x2F
                push(.punctuation, i, i + (close ? 2 : 1))
                i += close ? 2 : 1
                let nl = nameLen(i)
                push(.tagName, i, i + nl)
                i += nl
                while i < n, src[i] != 0x3E, src[i] != 0x3C {
                    let c = src[i]
                    if XMLSourceParser.isSpace(c) { i += 1; continue }
                    if c == 0x2F || c == 0x3D { push(.punctuation, i, i + 1); i += 1; continue }
                    if c == 0x22 || c == 0x27 {
                        var e = i + 1
                        var stop: Int? = nil
                        while e < n, src[e] != c {
                            if src[e] == 0x3C || src[e] == 0x3E { stop = e; break }
                            e += 1
                        }
                        let end = stop ?? (e < n ? e + 1 : n)
                        push(.attributeValue, i, end); i = end; continue
                    }
                    let al = nameLen(i)
                    if al > 0 {
                        let isNS = al >= 5 && starts("xmlns", i)
                        push(isNS ? .namespaceAttribute : .attributeName, i, i + al)
                        i += al
                        continue
                    }
                    var j = i
                    while j < n, !XMLSourceParser.isSpace(src[j]), ![0x3D, 0x2F, 0x3E, 0x22, 0x27, 0x3C].contains(src[j]) { j += 1 }
                    if j == i { j += 1 }
                    push(.invalid, i, j); i = j
                }
                if i < n, src[i] == 0x3E { push(.punctuation, i, i + 1); i += 1 }
                continue
            }
            if src[i] == 0x26 {
                var j = i + 1
                if j < n, src[j] == 0x23 {
                    j += 1
                    if j < n, src[j] == 0x78 { j += 1 }
                    while j < n, XMLSourceParser.isHex(src[j]) { j += 1 }
                } else {
                    while j < n, XMLSourceParser.isEntityChar(src[j]) { j += 1 }
                }
                if j < n, src[j] == 0x3B, j > i + 1 { push(.entity, i, j + 1); i = j + 1; continue }
                i += 1
                continue
            }
            var j = i + 1
            while j < n, src[j] != 0x3C, src[j] != 0x26 { j += 1 }
            i = j
        }
        var m = UTF16Mapper(bytes: src)
        return m.tokens(list)
    }
}
