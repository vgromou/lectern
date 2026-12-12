import Foundation

public enum JSONMode: String, Sendable, CaseIterable, Codable {
    /// Strict JSON (RFC 8259).
    case json
    /// JSON with comments and trailing commas.
    case jsonc
    /// One JSON value per line.
    case jsonLines
    /// YAML 1.2, read into the same tree (see `YAMLParser`).
    case yaml

    public var displayName: String {
        switch self {
        case .json: "JSON"
        case .jsonc: "JSONC"
        case .jsonLines: "JSON Lines"
        case .yaml: "YAML"
        }
    }
}

/// Format the user picked for a file: automatic or a fixed mode.
public enum JSONFormatChoice: String, Sendable, CaseIterable, Codable {
    case auto, json, jsonc, jsonLines, yaml

    public var fixedMode: JSONMode? {
        switch self {
        case .auto: nil
        case .json: .json
        case .jsonc: .jsonc
        case .jsonLines: .jsonLines
        case .yaml: .yaml
        }
    }
}

public enum JSONKind: UInt8, Sendable {
    case object, array, string, number, bool, null

    public var isContainer: Bool { self == .object || self == .array }
}

/// A node in the arena. Offsets are UTF-8 byte offsets in `JSONDocument.bytes`.
public struct JSONNodeRecord: Sendable {
    public var kind: JSONKind
    /// -1 for the root.
    public var parent: Int32
    /// Position among the parent's children.
    public var index: Int32
    /// Key token (with quotes) for object members, otherwise -1.
    public var keyStart: Int32
    public var keyEnd: Int32
    /// Raw value token; for containers from the opening to the closing bracket.
    public var valueStart: Int32
    public var valueEnd: Int32
    /// Children are `childIDs[childStart ..< childStart + childCount]`.
    public var childStart: Int32
    public var childCount: Int32
    public var depth: Int32
}

/// A segment of a path to a node.
public enum PathSegment: Sendable, Hashable, CustomStringConvertible {
    case key(String)
    case index(Int)

    public var description: String {
        switch self {
        case .key(let k): k
        case .index(let i): String(i)
        }
    }
}

/// Parsed JSON, JSONC, JSON Lines or YAML document. For YAML, `bytes` is the document written as JSON
/// (node ranges point into it) and `yaml` holds the source, its positions, comments, anchors and tags. Nodes are stored in a flat arena for speed;
/// node ids are pre-order (document order). Id 0 is the root when the document parsed.
public final class JSONDocument: @unchecked Sendable {
    public let bytes: [UInt8]
    public let mode: JSONMode
    public let nodes: [JSONNodeRecord]
    public let childIDs: [Int32]
    /// All parse errors. Empty when the document parsed; then `nodes` is non-empty.
    public let issues: [ParseIssue]
    public let lineIndex: LineIndex
    public let maxDepth: Int
    /// The source has `//` or `/* */` comments outside strings.
    public let hasComments: Bool
    /// Time spent parsing, in seconds.
    public internal(set) var parseDuration: TimeInterval = 0
    /// The YAML source side, in YAML mode.
    public let yaml: YAMLSource?

    init(bytes: [UInt8], mode: JSONMode, nodes: [JSONNodeRecord], childIDs: [Int32], issues: [ParseIssue], lineIndex: LineIndex, maxDepth: Int, hasComments: Bool, yaml: YAMLSource? = nil) {
        self.yaml = yaml
        self.bytes = bytes
        self.mode = mode
        self.nodes = nodes
        self.childIDs = childIDs
        self.issues = issues
        self.lineIndex = lineIndex
        self.maxDepth = maxDepth
        self.hasComments = hasComments
    }

    // MARK: Structure

    public var isParsed: Bool { issues.isEmpty && !nodes.isEmpty }
    public var root: Int? { nodes.isEmpty ? nil : 0 }
    public var nodeCount: Int { nodes.count }

    public func kind(_ id: Int) -> JSONKind { nodes[id].kind }
    public func parent(_ id: Int) -> Int? {
        let p = nodes[id].parent
        return p < 0 ? nil : Int(p)
    }
    public func childCount(_ id: Int) -> Int { Int(nodes[id].childCount) }
    public func child(_ id: Int, at i: Int) -> Int { Int(childIDs[Int(nodes[id].childStart) + i]) }
    public func children(_ id: Int) -> [Int] {
        let n = nodes[id]
        let s = Int(n.childStart)
        return (0..<Int(n.childCount)).map { Int(childIDs[s + $0]) }
    }
    public func depth(_ id: Int) -> Int { Int(nodes[id].depth) }
    public func isContainer(_ id: Int) -> Bool { nodes[id].kind.isContainer }

    /// True when `ancestor` is a proper ancestor of `id`.
    public func isAncestor(_ ancestor: Int, of id: Int) -> Bool {
        var p = nodes[id].parent
        while p >= 0 {
            if Int(p) == ancestor { return true }
            p = nodes[Int(p)].parent
        }
        return false
    }

    /// 1-based line of the node's value (or key, for object members). For YAML, the line in the YAML source.
    public func line(_ id: Int) -> Int {
        if let y = yaml, id < y.info.count { return y.lineIndex.line(ofByte: Int(y.info[id].start)) }
        let n = nodes[id]
        return lineIndex.line(ofByte: Int(n.keyStart >= 0 ? n.keyStart : n.valueStart))
    }

    // MARK: Keys and values

    /// Key of the node within its parent.
    public func segment(_ id: Int) -> PathSegment? {
        let n = nodes[id]
        guard n.parent >= 0 else { return nil }
        if n.keyStart >= 0 {
            return .key(JSONString.decode(bytes, Int(n.keyStart)..<Int(n.keyEnd)))
        }
        return .index(Int(n.index))
    }

    /// Key as text for the tree: the escaped key for object members, the index for array items.
    public func keyText(_ id: Int) -> String {
        switch segment(id) {
        case .key(let k): JSONString.escapeForDisplay(k)
        case .index(let i): String(i)
        case nil: ""
        }
    }

    public func path(_ id: Int) -> [PathSegment] {
        var out: [PathSegment] = []
        var cur = id
        while let s = segment(cur), let p = parent(cur) {
            out.append(s)
            cur = p
        }
        return out.reversed()
    }

    /// Raw token text of a scalar (numbers keep the exact text from the file).
    public func rawValue(_ id: Int) -> String {
        let n = nodes[id]
        return bytes.string(Int(n.valueStart)..<Int(n.valueEnd))
    }

    /// Decoded string value; for other scalars the raw text.
    public func stringValue(_ id: Int) -> String {
        let n = nodes[id]
        if n.kind == .string { return JSONString.decode(bytes, Int(n.valueStart)..<Int(n.valueEnd)) }
        return rawValue(id)
    }

    /// Value as shown in the tree: strings with escapes visible but without quotes; scalars raw.
    public func displayValue(_ id: Int) -> String {
        let n = nodes[id]
        if n.kind == .string { return JSONString.escapeForDisplay(stringValue(id)) }
        if n.kind.isContainer { return "" }
        return rawValue(id)
    }

    /// Bytes the whole subtree takes in the source.
    public func sourceRange(_ id: Int) -> Range<Int> {
        let n = nodes[id]
        let s = n.keyStart >= 0 ? Int(n.keyStart) : Int(n.valueStart)
        return s..<Int(n.valueEnd)
    }

    /// Number of nodes in the subtree, including the node itself.
    public func subtreeSize(_ id: Int) -> Int {
        // Pre-order ids: the subtree is contiguous and ends where the next sibling (or an ancestor's sibling) starts.
        var cur = id
        while true {
            guard let p = parent(cur) else { return nodes.count - id }
            let idx = Int(nodes[cur].index)
            if idx + 1 < childCount(p) { return child(p, at: idx + 1) - id }
            cur = p
        }
    }

    /// Integer token that a 64-bit double can't hold exactly (beyond ±2⁵³).
    public func isUnsafeInteger(_ id: Int) -> Bool {
        guard nodes[id].kind == .number else { return false }
        return NumberText.isUnsafeInteger(rawValue(id))
    }
}

/// Helpers for JSON string tokens.
public enum JSONString {
    /// Decodes a quoted JSON string token (quotes included in `range`). Tolerates bad escapes.
    public static func decode(_ b: [UInt8], _ range: Range<Int>) -> String {
        var start = range.lowerBound
        var end = range.upperBound
        if start < end, b[start] == UInt8(ascii: "\"") || b[start] == UInt8(ascii: "'") { start += 1 }
        if end > start, b[end - 1] == UInt8(ascii: "\"") || b[end - 1] == UInt8(ascii: "'") { end -= 1 }
        // Fast path: no escapes.
        var hasEscape = false
        for i in start..<end where b[i] == UInt8(ascii: "\\") { hasEscape = true; break }
        if !hasEscape { return b.string(start..<end) }

        var out = [UInt8]()
        out.reserveCapacity(end - start)
        var i = start
        var pendingHigh: UInt32? = nil
        func appendScalar(_ v: UInt32) {
            let s = Unicode.Scalar(v) ?? "\u{FFFD}"
            out.append(contentsOf: Array(String(Character(s)).utf8))
        }
        while i < end {
            let c = b[i]
            if c != UInt8(ascii: "\\") {
                if let h = pendingHigh { appendScalar(h); pendingHigh = nil }
                out.append(c)
                i += 1
                continue
            }
            guard i + 1 < end else { out.append(c); i += 1; continue }
            let e = b[i + 1]
            switch e {
            case UInt8(ascii: "u"):
                if i + 6 <= end, let v = hex4(b, i + 2) {
                    if (0xD800...0xDBFF).contains(v) {
                        if let h = pendingHigh { appendScalar(h) }
                        pendingHigh = v
                    } else if (0xDC00...0xDFFF).contains(v), let h = pendingHigh {
                        appendScalar(0x10000 + ((h - 0xD800) << 10) + (v - 0xDC00))
                        pendingHigh = nil
                    } else {
                        if let h = pendingHigh { appendScalar(h); pendingHigh = nil }
                        appendScalar(v)
                    }
                    i += 6
                    continue
                }
                out.append(c); i += 1; continue
            default:
                if let h = pendingHigh { appendScalar(h); pendingHigh = nil }
                switch e {
                case UInt8(ascii: "\""): out.append(0x22)
                case UInt8(ascii: "\\"): out.append(0x5C)
                case UInt8(ascii: "/"): out.append(0x2F)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "'"): out.append(0x27)
                default: out.append(c); out.append(e)
                }
                i += 2
            }
        }
        if let h = pendingHigh { appendScalar(h) }
        return String(decoding: out, as: UTF8.self)
    }

    static func hex4(_ b: [UInt8], _ at: Int) -> UInt32? {
        var v: UInt32 = 0
        for k in 0..<4 {
            let c = b[at + k]
            let d: UInt32
            switch c {
            case 0x30...0x39: d = UInt32(c - 0x30)
            case 0x41...0x46: d = UInt32(c - 0x41 + 10)
            case 0x61...0x66: d = UInt32(c - 0x61 + 10)
            default: return nil
            }
            v = v * 16 + d
        }
        return v
    }

    /// Quotes a string the way `JSON.stringify` does.
    public static func quote(_ s: String) -> String {
        "\"" + escapeForDisplay(s) + "\""
    }

    /// The inside of `JSON.stringify(s)`: escapes quotes, backslashes and control characters.
    public static func escapeForDisplay(_ s: String) -> String {
        var needs = false
        for u in s.utf8 where u < 0x20 || u == 0x22 || u == 0x5C { needs = true; break }
        if !needs { return s }
        var out = ""
        out.reserveCapacity(s.utf8.count + 8)
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if ch.value < 0x20 {
                    out += String(format: "\\u%04x", ch.value)
                } else {
                    out.unicodeScalars.append(ch)
                }
            }
        }
        return out
    }
}

public enum NumberText {
    /// An integer literal outside the range a Double represents exactly.
    public static func isUnsafeInteger(_ raw: String) -> Bool {
        var digits = Substring(raw)
        if digits.hasPrefix("-") { digits = digits.dropFirst() }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        let trimmed = digits.drop(while: { $0 == "0" })
        if trimmed.count < 16 { return false }
        if trimmed.count > 16 { return true }
        return trimmed > "9007199254740991"
    }

    /// The value as a double would print it, the way JavaScript's `String(Number(x))` does for common cases.
    public static func asDouble(_ raw: String) -> String {
        guard let d = Double(raw) else { return raw }
        if d == d.rounded(), abs(d) < 1e21 {
            return String(format: "%.0f", d)
        }
        return "\(d)"
    }
}
