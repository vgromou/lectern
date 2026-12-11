import Foundation

/// Line-based highlighting of Markdown source (port of `mdLineRuns` / `mdInline` from the Markdown mockup).
public enum MarkdownLexer {

    public static func tokens(_ text: String) -> [SyntaxToken] {
        var out: [SyntaxToken] = []
        let ns = text as NSString
        var lineStart = 0
        var first = true
        var inFrontMatter = false
        var inFence = false
        let length = ns.length
        while lineStart <= length {
            var lineEnd = lineStart
            while lineEnd < length, ns.character(at: lineEnd) != 0x0A { lineEnd += 1 }
            let line = ns.substring(with: NSRange(location: lineStart, length: lineEnd - lineStart))
            let base = lineStart
            func add(_ k: SyntaxKind, _ loc: Int, _ len: Int) {
                if len > 0, k != .plain { out.append(SyntaxToken(kind: k, range: NSRange(location: base + loc, length: len))) }
            }
            let lineLen = (line as NSString).length
            defer { first = false }
            if inFrontMatter {
                if line == "---" { inFrontMatter = false; add(.frontMatter, 0, lineLen) }
                else if let c = line.firstIndex(of: ":"), c != line.startIndex { add(.key, 0, (String(line[..<c]) as NSString).length) }
            } else if first && line == "---" {
                inFrontMatter = true
                add(.frontMatter, 0, lineLen)
            } else if line.hasPrefix("```") || line.hasPrefix("~~~") {
                inFence.toggle()
                add(.codeFence, 0, lineLen)
            } else if inFence {
                add(.inlineCode, 0, lineLen)
            } else if let m = prefixMatch(line, #"^#{1,6} "#) {
                add(.heading, 0, lineLen)
                _ = m
            } else if let m = prefixMatch(line, #"^> ?"#) {
                add(.quote, 0, m)
                inline(line, from: m, add: add, defaultKind: .quote)
            } else if let m = prefixMatch(line, #"^\s*([-*+] \[[ xX]\] |[-*+] |\d+[.)] )"#) {
                add(.listMarker, 0, m)
                inline(line, from: m, add: add, defaultKind: .plain)
            } else if let m = prefixMatch(line, #"^\[\^[^\]]+\]:"#) {
                add(.link, 0, m)
                inline(line, from: m, add: add, defaultKind: .plain)
            } else if line == "---" || line == "***" || line == "___" {
                add(.punctuation, 0, lineLen)
            } else if line.hasPrefix("|") {
                let u = Array(line.utf16)
                for (i, c) in u.enumerated() where c == 0x7C { add(.punctuation, i, 1) }
                inline(line, from: 0, add: add, defaultKind: .plain)
            } else {
                inline(line, from: 0, add: add, defaultKind: .plain)
            }
            lineStart = lineEnd + 1
        }
        return out.sorted { $0.range.location < $1.range.location }
    }

    static let inlinePattern = try! NSRegularExpression(pattern: #"`[^`]+`|\*\*[^*]+\*\*|==[^=]+==|~~[^~]+~~|\|\|[^|]+\|\||\[\[[^\]]+\]\]|\[\^[^\]]+\]|\[[^\]]+\]\([^)]+\)|<\/?[a-zA-Z][a-zA-Z0-9]*[^>]*>|\$[^$\s][^$]*\$"#)

    static func inline(_ line: String, from: Int, add: (SyntaxKind, Int, Int) -> Void, defaultKind: SyntaxKind) {
        let ns = line as NSString
        let range = NSRange(location: from, length: ns.length - from)
        inlinePattern.enumerateMatches(in: line, range: range) { m, _, _ in
            guard let r = m?.range else { return }
            let s = ns.substring(with: r)
            if s.hasPrefix("`") { add(.inlineCode, r.location, r.length) }
            else if s.hasPrefix("**") { add(.listMarker, r.location, 2); add(.strong, r.location + 2, r.length - 4); add(.listMarker, NSMaxRange(r) - 2, 2) }
            else if s.hasPrefix("==") || s.hasPrefix("~~") || s.hasPrefix("||") { add(.listMarker, r.location, 2); add(.emphasis, r.location + 2, r.length - 4); add(.listMarker, NSMaxRange(r) - 2, 2) }
            else if s.hasPrefix("[[") || s.hasPrefix("[^") { add(.link, r.location, r.length) }
            else if s.hasPrefix("[") {
                let k = (s as NSString).range(of: "](").location
                add(.link, r.location, k + 1)
                add(.url, r.location + k + 1, r.length - k - 1)
            } else if s.hasPrefix("<") { add(.html, r.location, r.length) }
            else if s.hasPrefix("$") { add(.math, r.location, r.length) }
        }
    }

    static func prefixMatch(_ line: String, _ pattern: String) -> Int? {
        guard let r = line.range(of: pattern, options: .regularExpression), r.lowerBound == line.startIndex else { return nil }
        return line.utf16.distance(from: line.utf16.startIndex, to: r.upperBound.samePosition(in: line.utf16) ?? line.utf16.endIndex)
    }
}
