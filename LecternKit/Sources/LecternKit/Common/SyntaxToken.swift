import Foundation

/// Highlighting classes shared by all source views. Colours live in the UI (Xcode-like palette).
public enum SyntaxKind: UInt8, Sendable, Hashable {
    case plain
    // JSON
    case key, string, number, literal, punctuation, comment
    // XML
    case tagName, attributeName, namespaceAttribute, attributeValue, entity, cdata, declaration, processingInstruction, doctype
    // Markdown
    case heading, emphasis, strong, inlineCode, codeFence, link, url, quote, listMarker, frontMatter, html, math
    // Code inside Markdown fences (highlight.js scopes)
    case codeKeyword, codeType, codeBuiltIn, codeTitle, codeAttribute, codeVariable, codeMeta
    case invalid
}

/// A highlighted run. `range` is in UTF-16 code units of the whole text (NSString indexing).
public struct SyntaxToken: Sendable, Hashable {
    public var kind: SyntaxKind
    public var range: NSRange

    public init(kind: SyntaxKind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

/// Converts sorted byte-range tokens to UTF-16 tokens in one pass.
struct UTF16Mapper {
    let bytes: [UInt8]
    private var byte = 0
    private var unit = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    /// UTF-16 offset for a byte offset; calls must be non-decreasing for linear time.
    mutating func offset(_ b: Int) -> Int {
        if b < byte { byte = 0; unit = 0 }
        unit += LineIndex.utf16Length(bytes, byte, b)
        byte = b
        return unit
    }

    mutating func tokens(_ list: [(SyntaxKind, Range<Int>)]) -> [SyntaxToken] {
        var out: [SyntaxToken] = []
        out.reserveCapacity(list.count)
        for (k, r) in list where k != .plain {
            let s = offset(r.lowerBound)
            let e = offset(r.upperBound)
            if e > s { out.append(SyntaxToken(kind: k, range: NSRange(location: s, length: e - s))) }
        }
        return out
    }
}
