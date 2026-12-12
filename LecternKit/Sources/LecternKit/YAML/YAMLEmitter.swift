import Foundation

/// Writes nodes of any `JSONDocument` as block-style YAML (two-space indent). Strings are left plain when
/// that reads back as the same string, multi-line strings become `|` blocks, everything else is double-quoted.
/// Numbers keep their text. Comments, anchors and tags are not written: this is the canonical form.
public enum YAMLEmitter {

    /// One node: a scalar on one line (or a `|` block), a container as block YAML.
    public static func format(_ doc: JSONDocument, node: Int) -> String {
        if !doc.isContainer(node) || doc.childCount(node) == 0 { return scalar(doc, node, indent: 0) }
        return lines(doc, node, indent: 0).joined(separator: "\n") + "\n"
    }

    /// The whole document. A YAML stream with several documents is written with `---` between them.
    public static func formatDocument(_ doc: JSONDocument) -> String {
        guard let root = doc.root else { return "" }
        if let y = doc.yaml, y.documentCount > 1 {
            return doc.children(root).map { "---\n" + documentText(doc, $0) }.joined()
        }
        return documentText(doc, root)
    }

    /// Several members of one mapping, or items of one list, as YAML.
    public static func formatMembers(_ doc: JSONDocument, _ ids: [Int], asMapping: Bool) -> String {
        ids.flatMap { id -> [String] in
            asMapping ? member(doc, id, key: doc.segment(id)?.description ?? "", indent: 0) : item(doc, id, indent: 0)
        }.joined(separator: "\n") + "\n"
    }

    static func documentText(_ doc: JSONDocument, _ id: Int) -> String {
        if doc.isContainer(id), doc.childCount(id) > 0 { return lines(doc, id, indent: 0).joined(separator: "\n") + "\n" }
        let s = scalar(doc, id, indent: 0)
        return s + "\n"
    }

    static func pad(_ n: Int) -> String { String(repeating: " ", count: n) }

    /// Lines of a non-empty container at `indent`, each with its full indentation.
    static func lines(_ doc: JSONDocument, _ id: Int, indent: Int) -> [String] {
        if doc.kind(id) == .object {
            return doc.children(id).flatMap { member(doc, $0, key: doc.segment($0)?.description ?? "", indent: indent) }
        }
        return doc.children(id).flatMap { item(doc, $0, indent: indent) }
    }

    static func member(_ doc: JSONDocument, _ id: Int, key: String, indent: Int) -> [String] {
        let head = pad(indent) + keyText(key) + ":"
        if doc.isContainer(id), doc.childCount(id) > 0 {
            return [head] + lines(doc, id, indent: indent + 2)
        }
        return [head + " " + scalar(doc, id, indent: indent + 2)]
    }

    static func item(_ doc: JSONDocument, _ id: Int, indent: Int) -> [String] {
        if doc.isContainer(id), doc.childCount(id) > 0 {
            var sub = lines(doc, id, indent: indent + 2)
            sub[0] = pad(indent) + "- " + sub[0].dropFirst(indent + 2)
            return sub
        }
        return [pad(indent) + "- " + scalar(doc, id, indent: indent + 2)]
    }

    /// A scalar or an empty container. Multi-line strings come back as `|` plus lines indented by `indent`.
    static func scalar(_ doc: JSONDocument, _ id: Int, indent: Int) -> String {
        switch doc.kind(id) {
        case .object: return "{}"
        case .array: return "[]"
        case .string:
            let s = doc.stringValue(id)
            if let block = literalBlock(s, indent: indent) { return block }
            return quotedIfNeeded(s)
        default: return doc.rawValue(id)
        }
    }

    static func keyText(_ k: String) -> String { quotedIfNeeded(k) }

    /// `|`, `|-` or `|+` with the text's lines, or nil when a block can't hold the string exactly.
    static func literalBlock(_ s: String, indent: Int) -> String? {
        guard s.contains("\n") else { return nil }
        for u in s.unicodeScalars where (u.value < 0x20 && u != "\n" && u != "\t") || u.value == 0x7F || u == "\u{85}" || u == "\u{2028}" || u == "\u{2029}" || u == "\u{FEFF}" {
            return nil
        }
        var body = Substring(s)
        var trailing = 0
        while body.hasSuffix("\n") { body = body.dropLast(); trailing += 1 }
        guard !body.isEmpty, let first = body.first, first != " ", first != "\t" else { return nil }
        let chomp = trailing == 0 ? "-" : trailing == 1 ? "" : "+"
        var out = "|" + chomp
        let content = trailing > 1 ? Substring(s.dropLast()) : body
        for line in content.split(separator: "\n", omittingEmptySubsequences: false) {
            out += "\n" + (line.isEmpty ? "" : pad(indent) + line)
        }
        return out
    }

    /// The string as plain text when YAML reads that back as the same string, otherwise double-quoted.
    public static func quotedIfNeeded(_ s: String) -> String {
        needsQuotes(s) ? JSONString.quote(s) : s
    }

    static func needsQuotes(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, let last = s.unicodeScalars.last else { return true }
        if " \t".unicodeScalars.contains(first) || " \t".unicodeScalars.contains(last) { return true }
        if ",[]{}#&*!|>'\"%@`".unicodeScalars.contains(first) { return true }
        if "-?:".unicodeScalars.contains(first) {
            let rest = s.unicodeScalars.dropFirst()
            if rest.isEmpty || rest.first == " " || rest.first == "\t" { return true }
        }
        if s.contains(": ") || s.contains(" #") || s.hasSuffix(":") { return true }
        for u in s.unicodeScalars where u.value < 0x20 || u.value == 0x7F || u == "\u{85}" || u == "\u{2028}" || u == "\u{2029}" || u == "\u{FEFF}" {
            return true
        }
        if YAMLParser.resolve(s, style: .plain, tag: nil).0 != .string { return true }
        // Words YAML 1.1 readers take as booleans or null.
        switch s.lowercased() {
        case "y", "n", "yes", "no", "on", "off", "~", ".inf", "-.inf", "+.inf", ".nan": return true
        default: break
        }
        if s.hasPrefix("---") || s.hasPrefix("...") { return true }
        return false
    }
}
