import Foundation

/// Serialises nodes back to JSON text (port of `fmtJSON`), and builds the one-line previews shown in the tree.
public enum JSONFormatter {

    /// Pretty JSON with two-space indent, or one line when `minified`. Numbers keep their raw text.
    public static func format(_ doc: JSONDocument, node: Int, minified: Bool = false, sortedKeys: Bool = false) -> String {
        var out = [UInt8]()
        out.reserveCapacity(min(doc.bytes.count * 2, Int(doc.nodes[node].valueEnd - doc.nodes[node].valueStart) * 2 + 16))
        write(doc, node, indent: 0, minified: minified, sorted: sortedKeys, into: &out)
        return String(decoding: out, as: UTF8.self)
    }

    /// Whole document. For JSON Lines the root is an array of the lines.
    public static func formatDocument(_ doc: JSONDocument, minified: Bool = false) -> String {
        guard let r = doc.root else { return "" }
        if doc.mode == .jsonLines && minified {
            return doc.children(r).map { format(doc, node: $0, minified: true) }.joined(separator: "\n")
        }
        return format(doc, node: r, minified: minified)
    }

    static func writeString(_ doc: JSONDocument, _ start: Int, _ end: Int, into out: inout [UInt8]) {
        // Reuse the raw token when it has no escapes; otherwise normalise like JSON.stringify.
        var plain = true
        for k in start..<end where doc.bytes[k] == 0x5C { plain = false; break }
        if plain {
            out.append(contentsOf: doc.bytes[start..<end])
        } else {
            out.append(contentsOf: Array(JSONString.quote(JSONString.decode(doc.bytes, start..<end)).utf8))
        }
    }

    static func write(_ doc: JSONDocument, _ id: Int, indent: Int, minified: Bool, sorted: Bool, into out: inout [UInt8]) {
        let n = doc.nodes[id]
        switch n.kind {
        case .string:
            writeString(doc, Int(n.valueStart), Int(n.valueEnd), into: &out)
        case .number, .bool, .null:
            out.append(contentsOf: doc.bytes[Int(n.valueStart)..<Int(n.valueEnd)])
        case .object, .array:
            let isObject = n.kind == .object
            out.append(isObject ? 0x7B : 0x5B)
            var kids = doc.children(id)
            if kids.isEmpty { out.append(isObject ? 0x7D : 0x5D); return }
            if sorted && isObject { kids = JSONSorting.sortedKeys(doc, kids) }
            for (i, k) in kids.enumerated() {
                if i > 0 { out.append(0x2C) }
                if !minified {
                    out.append(0x0A)
                    out.append(contentsOf: repeatElement(0x20, count: 2 * (indent + 1)))
                }
                if isObject {
                    let kn = doc.nodes[k]
                    writeString(doc, Int(kn.keyStart), Int(kn.keyEnd), into: &out)
                    out.append(0x3A)
                    if !minified { out.append(0x20) }
                }
                write(doc, k, indent: indent + 1, minified: minified, sorted: sorted, into: &out)
            }
            if !minified {
                out.append(0x0A)
                out.append(contentsOf: repeatElement(0x20, count: 2 * indent))
            }
            out.append(isObject ? 0x7D : 0x5D)
        }
    }

    // MARK: Previews

    /// Short form of a child inside a preview: strings cut to 15 characters, containers as `{…}` / `[…]`.
    public static func shortValue(_ doc: JSONDocument, _ id: Int) -> String {
        switch doc.kind(id) {
        case .string:
            let v = doc.stringValue(id)
            return "\"" + (v.count > 16 ? String(v.prefix(15)) + "…" : v) + "\""
        case .object: return doc.childCount(id) == 0 ? "{}" : "{…}"
        case .array: return doc.childCount(id) == 0 ? "[]" : "[…]"
        default: return doc.rawValue(id)
        }
    }

    /// One-line preview of a collapsed container, at most about `maxLength` characters.
    public static func preview(_ doc: JSONDocument, _ id: Int, maxLength: Int = 54) -> String {
        let isObject = doc.kind(id) == .object
        var parts: [String] = []
        var len = 0
        let count = doc.childCount(id)
        for i in 0..<count {
            let k = doc.child(id, at: i)
            let s = (isObject ? doc.keyText(k) + ": " : "") + shortValue(doc, k)
            if len + s.count > maxLength && !parts.isEmpty { parts.append("…"); break }
            parts.append(s)
            len += s.count + 2
        }
        return parts.joined(separator: ", ")
    }

    /// Size the subtree would take as one line of JSON, in bytes.
    public static func oneLineSize(_ doc: JSONDocument, _ id: Int) -> Int {
        format(doc, node: id, minified: true).utf8.count
    }
}

public enum JSONSorting {
    /// Children of an object sorted by key (display only).
    public static func sortedKeys(_ doc: JSONDocument, _ kids: [Int]) -> [Int] {
        let keyed = kids.map { (id: $0, key: doc.segment($0)?.description ?? "") }
        return keyed.sorted { a, b in
            let r = a.key.localizedStandardCompare(b.key)
            return r == .orderedSame ? a.id < b.id : r == .orderedAscending
        }.map(\.id)
    }
}
