import Foundation

/// A fenced code block in Markdown source, with UTF-16 ranges for the source view.
public struct MarkdownFence: Sendable, Hashable {
    /// The info string after the opening fence ("swift", "mermaid", "" when none).
    public var info: String
    /// The code between the fences (without the final line break).
    public var code: String
    /// UTF-16 range of the code in the whole text.
    public var contentRange: NSRange
    /// 1-based line of the opening fence.
    public var line: Int
    /// Key used to remember a language picked for this block: a hash of the code and its occurrence number.
    public var key: String
}

public enum MarkdownFences {
    /// Finds ``` and ~~~ fenced blocks (CommonMark rules: a closing fence uses the same character, at least as long).
    public static func scan(_ text: String) -> [MarkdownFence] {
        let ns = text as NSString
        let length = ns.length
        var out: [MarkdownFence] = []
        var seen: [String: Int] = [:]
        var lineStart = 0
        var lineNo = 1
        var open: (char: unichar, count: Int, indent: Int, info: String, start: Int, line: Int)?
        while lineStart <= length {
            var lineEnd = lineStart
            while lineEnd < length, ns.character(at: lineEnd) != 0x0A { lineEnd += 1 }
            // Leading spaces (up to 3) and the fence run.
            var i = lineStart
            while i < lineEnd, i - lineStart < 4, ns.character(at: i) == 0x20 { i += 1 }
            let indent = i - lineStart
            var run = 0
            let ch: unichar = i < lineEnd ? ns.character(at: i) : 0
            if indent < 4, ch == 0x60 || ch == 0x7E {
                while i + run < lineEnd, ns.character(at: i + run) == ch { run += 1 }
            }
            if let o = open {
                let rest = ns.substring(with: NSRange(location: i + run, length: lineEnd - i - run)).trimmingCharacters(in: .whitespaces)
                if run >= o.count, ch == o.char, rest.isEmpty {
                    let end = max(o.start, lineStart - 1)
                    let range = NSRange(location: o.start, length: max(0, end - o.start))
                    let code = ns.substring(with: range)
                    let h = jsHash(code)
                    let n = seen[h, default: 0]
                    seen[h] = n + 1
                    out.append(MarkdownFence(info: o.info, code: code, contentRange: range, line: o.line, key: "\(h):\(n)"))
                    open = nil
                }
            } else if run >= 3 {
                let info = ns.substring(with: NSRange(location: i + run, length: lineEnd - i - run)).trimmingCharacters(in: .whitespaces)
                if !(ch == 0x60 && info.contains("`")) {
                    open = (ch, run, indent, info, min(lineEnd + 1, length), lineNo)
                }
            }
            lineStart = lineEnd + 1
            lineNo += 1
        }
        return out
    }

    /// djb2 over UTF-16 code units, as `hash()` in the renderer (web/src/main.js), in lowercase hex.
    public static func jsHash(_ s: String) -> String {
        var h: Int32 = 5381
        for u in s.utf16 { h = (h &<< 5) &+ h &+ Int32(u) }
        return String(UInt32(bitPattern: h), radix: 16)
    }
}
