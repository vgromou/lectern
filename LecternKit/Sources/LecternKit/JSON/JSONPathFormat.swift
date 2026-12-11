import Foundation

/// Path notations offered in the path bar for JSON.
public enum JSONPathFormat: String, Sendable, CaseIterable, Codable {
    case jsonPath, javaScript, jq, pointer

    public var displayName: String {
        switch self {
        case .jsonPath: "JSONPath"
        case .javaScript: "JavaScript"
        case .jq: "jq"
        case .pointer: "JSON Pointer"
        }
    }

    static func isIdentifier(_ s: String) -> Bool {
        guard let f = s.utf8.first else { return false }
        func start(_ c: UInt8) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x24 }
        guard start(f) else { return false }
        return s.utf8.dropFirst().allSatisfy { start($0) || ($0 >= 0x30 && $0 <= 0x39) }
    }

    /// The path split into pieces, one per crumb (port of `pieces`). The first piece is the root (`$`, `data`).
    public func pieces(_ path: [PathSegment]) -> [String] {
        if self == .pointer {
            return path.map { "/" + $0.description.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1") }
        }
        var out: [String] = [self == .javaScript ? "data" : self == .jq ? "" : "$"]
        for (i, s) in path.enumerated() {
            switch s {
            case .index(let n):
                out.append((self == .jq && i == 0 ? "." : "") + "[\(n)]")
            case .key(let k):
                if Self.isIdentifier(k) {
                    out.append("." + k)
                } else if self == .jsonPath {
                    out.append("['" + k.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "']")
                } else if self == .jq {
                    out.append("." + JSONString.quote(k))
                } else {
                    out.append("[" + JSONString.quote(k) + "]")
                }
            }
        }
        if self == .jq {
            if path.isEmpty { out[0] = "." } else { out.removeFirst() }
        }
        return out
    }

    public func format(_ path: [PathSegment]) -> String {
        let p = pieces(path).joined()
        return self == .pointer && p.isEmpty ? "" : p
    }
}

/// A `$…` path typed in the search field (port of `parsePathQuery`).
public struct JSONPathQuery: Sendable, Equatable {
    public var segments: [PathSegment]
    /// The text after `$` could not be read completely.
    public var isIncomplete: Bool

    public static func parse(_ q: String) -> JSONPathQuery {
        let s = Array(q.unicodeScalars)
        var segs: [PathSegment] = []
        var i = 1
        func isWord(_ c: Unicode.Scalar) -> Bool {
            c.isASCII && (c.properties.isAlphabetic || ("0"..."9").contains(c) || c == "_" || c == "$")
        }
        while i < s.count {
            if s[i] == ".", i + 1 < s.count, s[i + 1].isASCII, s[i + 1].properties.isAlphabetic || s[i + 1] == "_" || s[i + 1] == "$" {
                var j = i + 1
                while j < s.count, isWord(s[j]) { j += 1 }
                segs.append(.key(String(String.UnicodeScalarView(s[(i + 1)..<j]))))
                i = j
                continue
            }
            if s[i] == "[" {
                var j = i + 1
                if j < s.count, ("0"..."9").contains(s[j]) {
                    while j < s.count, ("0"..."9").contains(s[j]) { j += 1 }
                    if j < s.count, s[j] == "]" {
                        segs.append(.index(Int(String(String.UnicodeScalarView(s[(i + 1)..<j]))) ?? 0))
                        i = j + 1
                        continue
                    }
                    return JSONPathQuery(segments: segs, isIncomplete: true)
                }
                while j < s.count, s[j] == " " || s[j] == "\t" { j += 1 }
                if j < s.count, s[j] == "'" || s[j] == "\"" {
                    let quote = s[j]
                    var k = j + 1
                    var key = String.UnicodeScalarView()
                    var closed = false
                    while k < s.count {
                        if s[k] == "\\", k + 1 < s.count { key.append(s[k + 1]); k += 2; continue }
                        if s[k] == "\\" { break }
                        if s[k] == quote { closed = true; k += 1; break }
                        key.append(s[k]); k += 1
                    }
                    if closed {
                        while k < s.count, s[k] == " " || s[k] == "\t" { k += 1 }
                        if k < s.count, s[k] == "]" {
                            segs.append(.key(String(key)))
                            i = k + 1
                            continue
                        }
                    }
                }
            }
            return JSONPathQuery(segments: segs, isIncomplete: true)
        }
        return JSONPathQuery(segments: segs, isIncomplete: false)
    }

    /// The node the path points to; keys match object members only, indices array items only.
    public func resolve(in doc: JSONDocument) -> Int? {
        guard !isIncomplete, !segments.isEmpty, var n = doc.root else { return nil }
        for seg in segments {
            guard doc.isContainer(n) else { return nil }
            var found: Int? = nil
            switch seg {
            case .index(let i):
                if doc.kind(n) == .array, i < doc.childCount(n) { found = doc.child(n, at: i) }
            case .key(let k):
                if doc.kind(n) == .object {
                    // Last match wins for duplicate keys? The mockup takes the first; keep that.
                    for c in doc.children(n) where doc.segment(c) == .key(k) { found = c; break }
                }
            }
            guard let f = found else { return nil }
            n = f
        }
        return n
    }
}
