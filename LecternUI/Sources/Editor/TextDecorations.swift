import Foundation

/// A parse problem located in the text shown by a text view.
nonisolated public struct TextIssue: Hashable, Sendable {
    /// 0-based line in the displayed text.
    public var line: Int
    /// UTF-16 range in the displayed text (underlined with a wave).
    public var range: NSRange
    public var message: String

    public init(line: Int, range: NSRange, message: String) {
        self.line = line
        self.range = range
        self.message = message
    }
}

/// Syntax colours and error marks for a text view. Compared by `version` only,
/// so big token arrays are never diffed.
nonisolated public struct SyntaxDecorations: Equatable {
    public var version: Int
    public var tokens: [SyntaxToken]
    public var issues: [TextIssue]

    public init(version: Int = 0, tokens: [SyntaxToken] = [], issues: [TextIssue] = []) {
        self.version = version
        self.tokens = tokens
        self.issues = issues
    }

    public static func == (a: Self, b: Self) -> Bool { a.version == b.version }
}

/// Search matches in a text view.
nonisolated public struct SearchDecorations: Equatable {
    public var matches: [NSRange]
    public var current: Int?

    public init(matches: [NSRange] = [], current: Int? = nil) {
        self.matches = matches
        self.current = current
    }
}

/// Fast UTF-16 line starts for a string (line breaks: \n, \r\n, \r).
nonisolated public struct UTF16Lines: Sendable {
    public private(set) var starts: [Int] = [0]
    public private(set) var length = 0

    public init(_ text: String) {
        var starts = [0]
        var offset = 0
        var prevCR = false
        let scan: (UnsafeBufferPointer<UInt8>) -> Void = { buf in
            for b in buf {
                if b < 0x80 {
                    offset += 1
                    if b == 0x0A {
                        if prevCR { starts[starts.count - 1] = offset } else { starts.append(offset) }
                        prevCR = false
                    } else if b == 0x0D {
                        starts.append(offset)
                        prevCR = true
                    } else {
                        prevCR = false
                    }
                } else {
                    prevCR = false
                    if b >= 0xF0 { offset += 2 } else if b >= 0xC0 { offset += 1 }
                }
            }
        }
        var t = text
        t.withUTF8 { scan($0) }
        self.starts = starts
        self.length = offset
    }

    public var count: Int { starts.count }

    /// Length of the longest line in UTF-16 units, line break included.
    public var longest: Int {
        var best = 0
        for i in 0..<starts.count {
            let end = i + 1 < starts.count ? starts[i + 1] : length
            best = max(best, end - starts[i])
        }
        return best
    }

    /// 0-based line containing a UTF-16 offset.
    public func line(at offset: Int) -> Int {
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// UTF-16 range of a line without its line break.
    public func range(ofLine line: Int, in text: NSString) -> NSRange {
        guard line >= 0, line < starts.count else { return NSRange(location: length, length: 0) }
        let start = starts[line]
        var end = line + 1 < starts.count ? starts[line + 1] : length
        while end > start {
            let c = text.character(at: end - 1)
            if c == 0x0A || c == 0x0D { end -= 1 } else { break }
        }
        return NSRange(location: start, length: end - start)
    }
}
