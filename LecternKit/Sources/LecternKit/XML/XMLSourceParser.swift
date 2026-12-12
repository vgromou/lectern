import Foundation

/// Raw node produced by the recovering XML parser (before shaping for display).
public final class XMLRawNode: @unchecked Sendable {
    public enum Kind: UInt8, Sendable { case document, element, attribute, text, cdata, comment, processingInstruction }

    public let kind: Kind
    /// Element/attribute name or PI target.
    public var name: String
    /// Decoded value for attributes, text, CDATA, comments, PI data.
    public var value: String
    public var attributes: [XMLRawNode] = []
    public var children: [XMLRawNode] = []
    /// Byte offset of the node's start in the UTF-8 source.
    public let position: Int
    public let line: Int
    /// End of the element (after its closing tag), for source ranges.
    public var endPosition: Int
    public var namespaceURI: String = ""
    public var prefix: String = ""

    init(kind: Kind, name: String = "", value: String = "", position: Int, line: Int) {
        self.kind = kind
        self.name = name
        self.value = value
        self.position = position
        self.line = line
        self.endPosition = position
    }
}

public struct XMLDeclarationInfo: Sendable, Equatable {
    public var version: String?
    public var encoding: String?
    public var standalone: String?
}

public struct XMLParseResult: @unchecked Sendable {
    public let document: XMLRawNode
    public let issues: [ParseIssue]
    public let declaration: XMLDeclarationInfo?
    public let doctype: String
    public let bytes: [UInt8]
    public let lineIndex: LineIndex
}

/// Recovering XML parser: never stops at the first error, collects all of them with positions.
/// Port of `parseXML` from the XML mockup, working on UTF-8 bytes.
public enum XMLSourceParser {

    static let predefinedEntities: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'"]
    static let xmlNamespace = "http://www.w3.org/XML/1998/namespace"

    public static func parse(_ text: String) -> XMLParseResult {
        parse(bytes: Array(text.utf8))
    }

    @inline(__always) static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D }
    @inline(__always) static func isNameStart(_ c: UInt8) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x3A || c >= 0xC3
    }
    @inline(__always) static func isNameChar(_ c: UInt8) -> Bool {
        isNameStart(c) || (c >= 0x30 && c <= 0x39) || c == 0x2E || c == 0x2D || c >= 0x80
    }

    public static func parse(bytes: [UInt8]) -> XMLParseResult {
        bytes.withUnsafeBufferPointer { parse(src: $0, array: bytes) }
    }

    private static func parse(src: UnsafeBufferPointer<UInt8>, array: [UInt8]) -> XMLParseResult {
        let lines = LineIndex(bytes: array)
        var issues = IssueBuilder(bytes: array, lines: lines)
        let n = src.count
        let doc = XMLRawNode(kind: .document, position: 0, line: 1)
        var stack: [XMLRawNode] = [doc]
        var entities: [String: String] = [:]
        var decl: XMLDeclarationInfo? = nil
        var doctype = ""
        var rootSeen = false
        var i = 0
        let bomLength = (n >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF) ? 3 : 0
        i = bomLength

        // Name interning keeps repeated tag names from allocating again.
        var names: [ArraySlice<UInt8>: String] = [:]
        // Small direct-mapped cache in front of the dictionary: most names repeat their neighbours.
        var recent = [(start: Int, length: Int, name: String)](repeating: (0, 0, ""), count: 64)
        func nameLength(_ p: Int) -> Int {
            guard p < n, isNameStart(src[p]) else { return 0 }
            var j = p + 1
            while j < n, isNameChar(src[j]) { j += 1 }
            return j - p
        }
        func nameString(_ p: Int, _ len: Int) -> String {
            let slot = (Int(src[p]) &* 31 &+ len &* 7 &+ Int(src[p + len - 1])) & 63
            let c = recent[slot]
            if c.length == len {
                var k = 0
                while k < len, src[c.start + k] == src[p + k] { k += 1 }
                if k == len { return c.name }
            }
            let slice = array[p..<(p + len)]
            if let s = names[slice] { recent[slot] = (p, len, s); return s }
            let s = String(decoding: slice, as: UTF8.self)
            names[slice] = s
            recent[slot] = (p, len, s)
            return s
        }
        func startsWith(_ s: StaticString, at p: Int) -> Bool {
            let len = s.utf8CodeUnitCount
            guard p + len <= n else { return false }
            let ptr = s.utf8Start
            for k in 0..<len where src[p + k] != ptr[k] { return false }
            return true
        }
        func find(_ s: StaticString, from p: Int) -> Int? {
            let len = s.utf8CodeUnitCount
            let ptr = s.utf8Start
            var j = p
            let first = ptr[0]
            while j + len <= n {
                if src[j] == first {
                    var ok = true
                    for k in 1..<len where src[j + k] != ptr[k] { ok = false; break }
                    if ok { return j }
                }
                j += 1
            }
            return nil
        }
        // Positions mostly grow, so lines are counted forward from the last lookup.
        var linePos = 0, lineNo = 1
        func lineAt(_ p: Int) -> Int {
            if p < linePos { return lines.line(ofByte: p) }
            var k = linePos
            var l = lineNo
            while k < p { if src[k] == 0x0A { l += 1 }; k += 1 }
            linePos = p
            lineNo = l
            return l
        }

        /// Decodes entities in `src[from..<to]`, reporting errors at their positions.
        func decode(_ from: Int, _ to: Int, reportLessThan: Bool = true) -> String {
            var hasSpecial = false
            for k in from..<to where src[k] == 0x26 || src[k] == 0x3C { hasSpecial = true; break }
            if !hasSpecial { return src.string(from..<to) }
            var out = [UInt8]()
            out.reserveCapacity(to - from)
            var k = from
            while k < to {
                let c = src[k]
                if c == 0x3C {
                    if reportLessThan { issues.add(.lessThanInText, at: k) }
                    out.append(c); k += 1; continue
                }
                if c != 0x26 { out.append(c); k += 1; continue }
                // &...;
                var j = k + 1
                var entity: String? = nil
                if j < to, src[j] == 0x23 { // #
                    j += 1
                    let hex = j < to && src[j] == 0x78
                    if hex { j += 1 }
                    let ds = j
                    while j < to, hex ? isHex(src[j]) : (src[j] >= 0x30 && src[j] <= 0x39) { j += 1 }
                    if j > ds, j < to, src[j] == 0x3B {
                        let digits = src.string(ds..<j)
                        let full = src.string(k..<(j + 1))
                        if let v = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(v) {
                            out.append(contentsOf: Array(String(Character(scalar)).utf8))
                        } else {
                            issues.add(.invalidCharacterReference(full), at: k, byteLength: j + 1 - k)
                        }
                        k = j + 1
                        continue
                    }
                } else if j < to, (src[j] >= 0x41 && src[j] <= 0x5A) || (src[j] >= 0x61 && src[j] <= 0x7A) || src[j] == 0x5F {
                    let ns = j
                    while j < to, isEntityChar(src[j]) { j += 1 }
                    if j < to, src[j] == 0x3B { entity = src.string(ns..<j) }
                }
                guard let e = entity else {
                    issues.add(.ampersandWithoutEntity, at: k)
                    out.append(c); k += 1; continue
                }
                if let v = predefinedEntities[e] ?? entities[e] {
                    out.append(contentsOf: Array(v.utf8))
                } else {
                    issues.add(.unknownEntity("&" + e + ";"), at: k, byteLength: j + 1 - k)
                    out.append(contentsOf: src[k...j])
                }
                k = j + 1
            }
            return String(decoding: out, as: UTF8.self)
        }

        func startsMarkup(_ p: Int) -> Bool {
            guard p + 1 < n, src[p] == 0x3C else { return false }
            let d = src[p + 1]
            return d == 0x21 || d == 0x3F || d == 0x2F || isNameStart(d)
        }

        while i < n {
            if !startsMarkup(i) {
                var j = i + 1
                while j < n, !startsMarkup(j) { j += 1 }
                let top = stack[stack.count - 1]
                if top === doc {
                    var s = i
                    while s < j, isSpace(src[s]) { s += 1 }
                    if s < j {
                        var e = j
                        while e > s, isSpace(src[e - 1]) { e -= 1 }
                        issues.add(.textOutsideRoot, at: s, byteLength: e - s)
                    }
                } else {
                    var blank = true
                    var k = i
                    while k < j { if !isSpace(src[k]) { blank = false; break }; k += 1 }
                    // Whitespace between tags is kept as an empty text node: display and serialising drop it anyway.
                    if !blank, let at = findRange("]]>", in: array, from: i, to: j) { issues.add(.cdataEndInText, at: at, byteLength: 3) }
                    let node = XMLRawNode(kind: .text, value: blank ? "" : decode(i, j), position: i, line: lineAt(i))
                    node.endPosition = j
                    top.children.append(node)
                }
                i = j
                continue
            }
            let start = i
            let ln = lineAt(i)
            if startsWith("<!--", at: i) {
                let e = find("-->", from: i + 4)
                let bodyEnd = e ?? n
                if e == nil {
                    issues.add(.unclosedXMLComment, at: i, byteLength: 4)
                } else if let dd = findRange("--", in: array, from: i + 4, to: bodyEnd) {
                    issues.add(.doubleHyphenInComment, at: dd, byteLength: 2)
                }
                let node = XMLRawNode(kind: .comment, value: src.string((i + 4)..<bodyEnd).trimmingCharacters(in: .whitespacesAndNewlines), position: i, line: ln)
                i = e.map { $0 + 3 } ?? n
                node.endPosition = i
                stack[stack.count - 1].children.append(node)
                continue
            }
            if startsWith("<![CDATA[", at: i) {
                let e = find("]]>", from: i + 9)
                if e == nil { issues.add(.unclosedCDATA, at: i, byteLength: 9) }
                if stack[stack.count - 1] === doc {
                    issues.add(.cdataOutsideRoot, at: i, byteLength: 9)
                } else {
                    let node = XMLRawNode(kind: .cdata, value: src.string((i + 9)..<(e ?? n)), position: i, line: ln)
                    node.endPosition = e.map { $0 + 3 } ?? n
                    stack[stack.count - 1].children.append(node)
                }
                i = e.map { $0 + 3 } ?? n
                continue
            }
            if startsWith("<!", at: i) {
                var j = i + 2, br = 0
                while j < n, !(src[j] == 0x3E && br == 0) {
                    if src[j] == 0x5B { br += 1 } else if src[j] == 0x5D { br -= 1 }
                    j += 1
                }
                let body = src.string(i..<min(n, j + 1))
                if body.count >= 10, body.prefix(9).uppercased() == "<!DOCTYPE", body.unicodeScalars.dropFirst(9).first.map({ CharacterSet.whitespacesAndNewlines.contains($0) }) == true {
                    if rootSeen { issues.add(.doctypeAfterRoot, at: i, byteLength: 9) }
                    doctype = body
                    for (name, value) in parseEntityDeclarations(body) { entities[name] = value }
                } else {
                    issues.add(.unknownMarkup, at: i, byteLength: 2)
                }
                if j >= n { issues.add(.unclosedMarkup, at: i, byteLength: 2) }
                i = j + 1
                continue
            }
            if startsWith("<?", at: i) {
                let e = find("?>", from: i + 2)
                let tl = nameLength(i + 2)
                let target = tl > 0 ? nameString(i + 2, tl) : ""
                let data = src.string((i + 2 + tl)..<max(i + 2 + tl, e ?? n)).trimmingCharacters(in: .whitespacesAndNewlines)
                if e == nil { issues.add(.unclosedProcessingInstruction, at: i, byteLength: 2) }
                if target.isEmpty {
                    issues.add(.processingInstructionWithoutName, at: i, byteLength: 2)
                } else if target.lowercased() == "xml" {
                    if start > bomLength { issues.add(.xmlDeclarationNotAtStart, at: i, byteLength: 5) }
                    decl = parseDeclaration(data)
                } else {
                    let node = XMLRawNode(kind: .processingInstruction, name: target, value: data, position: i, line: ln)
                    node.endPosition = e.map { $0 + 2 } ?? n
                    stack[stack.count - 1].children.append(node)
                }
                i = e.map { $0 + 2 } ?? n
                continue
            }
            if src[i + 1] == 0x2F { // </
                let nl = nameLength(i + 2)
                let nm = nl > 0 ? nameString(i + 2, nl) : ""
                var j = i + 2 + nl
                while j < n, isSpace(src[j]) { j += 1 }
                if j >= n || src[j] != 0x3E {
                    issues.add(nm.isEmpty ? .closingTagWithoutName : .expectedGreaterThan(nm), at: j < n ? j : i)
                } else {
                    j += 1
                }
                if nm.isEmpty { i = j; continue }
                var k = stack.count - 1
                while k > 0, stack[k].name != nm { k -= 1 }
                if k > 0 {
                    for u in stride(from: stack.count - 1, to: k, by: -1) {
                        issues.add(.unclosedTag(stack[u].name), at: stack[u].position, byteLength: stack[u].name.utf8.count + 1)
                        stack[u].endPosition = i
                    }
                    stack[k].endPosition = j
                    stack.removeSubrange(k...)
                } else {
                    var c = stack.count - 1
                    let lower = nm.lowercased()
                    while c > 0, stack[c].name.lowercased() != lower { c -= 1 }
                    if c > 0 {
                        issues.add(.closingTagCaseMismatch(closing: nm, opening: stack[c].name), at: i, byteLength: nl + 3)
                        for u in stride(from: stack.count - 1, to: c, by: -1) {
                            issues.add(.unclosedTag(stack[u].name), at: stack[u].position, byteLength: stack[u].name.utf8.count + 1)
                            stack[u].endPosition = i
                        }
                        stack[c].endPosition = j
                        stack.removeSubrange(c...)
                    } else {
                        issues.add(.extraClosingTag(nm), at: i, byteLength: nl + 3)
                    }
                }
                i = j
                continue
            }
            // Opening tag.
            let nl = nameLength(i + 1)
            let nm = nameString(i + 1, nl)
            var j = i + 1 + nl
            let node = XMLRawNode(kind: .element, name: nm, position: i, line: ln)
            var closed = false, selfClosing = false
            while true {
                let w0 = j
                while j < n, isSpace(src[j]) { j += 1 }
                if j >= n { issues.add(.truncatedTag(nm), at: i, byteLength: nl + 1); break }
                if src[j] == 0x3E { j += 1; closed = true; break }
                if src[j] == 0x2F, j + 1 < n, src[j + 1] == 0x3E { j += 2; closed = true; selfClosing = true; break }
                if src[j] == 0x3C { issues.add(.truncatedTag(nm), at: j); break }
                let al = nameLength(j)
                if al == 0 {
                    let len = scalarLength(src[j])
                    issues.add(.unexpectedCharacterInTag(src.string(j..<min(n, j + len))), at: j, byteLength: len)
                    j += len
                    continue
                }
                let an = nameString(j, al)
                if j == w0 { issues.add(.missingSpaceBetweenAttributes, at: j, byteLength: al) }
                let ap = j
                j += al
                while j < n, isSpace(src[j]) { j += 1 }
                var value = ""
                if j < n, src[j] == 0x3D { // =
                    j += 1
                    while j < n, isSpace(src[j]) { j += 1 }
                    let q: UInt8 = j < n ? src[j] : 0
                    if q == 0x22 || q == 0x27 {
                        var e = j + 1
                        var stop: Int? = nil
                        while e < n, src[e] != q {
                            if src[e] == 0x3C || src[e] == 0x3E { stop = e; break }
                            e += 1
                        }
                        if e >= n || stop != nil {
                            issues.add(.unclosedAttributeValue, at: j)
                            let s = stop ?? n
                            value = decode(j + 1, s)
                            j = s
                        } else {
                            value = decode(j + 1, e)
                            j = e + 1
                        }
                    } else {
                        var e = j
                        while e < n, !isSpace(src[e]), src[e] != 0x3E, src[e] != 0x2F { e += 1 }
                        let raw = src.string(j..<e)
                        if raw.isEmpty {
                            issues.add(.missingValueAfterEquals, at: j)
                        } else {
                            issues.add(.unquotedAttributeValue(name: an, value: raw), at: j, byteLength: e - j)
                        }
                        value = raw
                        j = e
                    }
                } else {
                    issues.add(.attributeWithoutValue(an), at: ap, byteLength: al)
                }
                if node.attributes.contains(where: { $0.name == an }) {
                    issues.add(.duplicateAttribute(an), at: ap, byteLength: al)
                } else {
                    let attr = XMLRawNode(kind: .attribute, name: an, value: value, position: ap, line: lineAt(ap))
                    node.attributes.append(attr)
                }
            }
            if stack[stack.count - 1] === doc {
                if rootSeen { issues.add(.secondRoot(nm), at: i, byteLength: nl + 1) }
                rootSeen = true
            }
            stack[stack.count - 1].children.append(node)
            node.endPosition = j
            i = j
            if closed && !selfClosing { stack.append(node) }
        }
        if stack.count > 1 {
            for u in stride(from: stack.count - 1, to: 0, by: -1) {
                issues.add(.unclosedTag(stack[u].name), at: stack[u].position, byteLength: stack[u].name.utf8.count + 1)
                stack[u].endPosition = n
            }
        }
        if !rootSeen && issues.issues.isEmpty { issues.add(.noRootElement, at: 0) }
        doc.endPosition = n

        // Namespaces.
        func prefixOf(_ q: String) -> String {
            let u = q.utf8
            guard let c = u.firstIndex(of: 0x3A), c != u.startIndex else { return "" }
            return String(q[..<c])
        }
        func nsWalk(_ node: XMLRawNode, _ scope: [String: String], _ defaultNS: String) {
            guard node.kind == .element else { return }
            var sc = scope
            var def = defaultNS
            for a in node.attributes where a.name.utf8.first == 0x78 { // x
                if a.name == "xmlns" { sc[""] = a.value; def = a.value }
                else if a.name.hasPrefix("xmlns:") { sc[String(a.name.dropFirst(6))] = a.value }
            }
            let ep = prefixOf(node.name)
            if ep.isEmpty {
                node.namespaceURI = def
            } else {
                if ep != "xml", sc[ep] == nil { issues.add(.undeclaredPrefix(ep), at: node.position + 1, byteLength: ep.utf8.count) }
                node.namespaceURI = sc[ep] ?? ""
                node.prefix = ep
            }
            for a in node.attributes {
                let p = prefixOf(a.name)
                guard !p.isEmpty else { continue }
                if p != "xmlns", p != "xml", sc[p] == nil { issues.add(.undeclaredPrefix(p), at: a.position, byteLength: p.utf8.count) }
                a.namespaceURI = p != "xmlns" ? (sc[p] ?? "") : ""
                a.prefix = p
            }
            for k in node.children where k.kind == .element { nsWalk(k, sc, def) }
        }
        for k in doc.children { nsWalk(k, ["xml": xmlNamespace], "") }

        // Sort by position and drop exact duplicates.
        var seenKeys = Set<String>()
        let sorted = issues.issues.enumerated().sorted { ($0.element.byteRange.lowerBound, $0.offset) < ($1.element.byteRange.lowerBound, $1.offset) }.map(\.element)
        let unique = sorted.filter { seenKeys.insert("\($0.byteRange.lowerBound)|\($0.kind)").inserted }
        return XMLParseResult(document: doc, issues: unique, declaration: decl, doctype: doctype, bytes: array, lineIndex: lines)
    }

    @inline(__always) static func isHex(_ c: UInt8) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)
    }
    @inline(__always) static func isEntityChar(_ c: UInt8) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x2E || c == 0x2D
    }
    @inline(__always) static func scalarLength(_ c: UInt8) -> Int {
        c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4
    }

    static func findRange(_ s: StaticString, in src: [UInt8], from: Int, to: Int) -> Int? {
        let len = s.utf8CodeUnitCount
        let p = s.utf8Start
        var j = from
        while j + len <= to {
            var ok = true
            for k in 0..<len where src[j + k] != p[k] { ok = false; break }
            if ok { return j }
            j += 1
        }
        return nil
    }

    static func parseDeclaration(_ data: String) -> XMLDeclarationInfo {
        var info = XMLDeclarationInfo()
        for (k, v) in pseudoAttributes(data) {
            switch k {
            case "version": info.version = v
            case "encoding": info.encoding = v
            case "standalone": info.standalone = v
            default: break
            }
        }
        return info
    }

    /// `name="value"` pairs in a declaration or PI.
    static func pseudoAttributes(_ s: String) -> [(String, String)] {
        var out: [(String, String)] = []
        let u = Array(s.unicodeScalars)
        var i = 0
        while i < u.count {
            guard u[i].properties.isAlphabetic || u[i] == "_" else { i += 1; continue }
            var j = i
            while j < u.count, u[j].properties.isAlphabetic || u[j].properties.numericType != nil || u[j] == "_" { j += 1 }
            let key = String(String.UnicodeScalarView(u[i..<j]))
            var k = j
            while k < u.count, u[k] == " " || u[k] == "\t" || u[k] == "\n" || u[k] == "\r" { k += 1 }
            guard k < u.count, u[k] == "=" else { i = j; continue }
            k += 1
            while k < u.count, u[k] == " " || u[k] == "\t" || u[k] == "\n" || u[k] == "\r" { k += 1 }
            guard k < u.count, u[k] == "\"" || u[k] == "'" else { i = k; continue }
            let q = u[k]
            var e = k + 1
            while e < u.count, u[e] != q { e += 1 }
            guard e < u.count else { break }
            out.append((key, String(String.UnicodeScalarView(u[(k + 1)..<e]))))
            i = e + 1
        }
        return out
    }

    /// `<!ENTITY name "value">` declarations inside a DOCTYPE.
    static func parseEntityDeclarations(_ doctype: String) -> [(String, String)] {
        var out: [(String, String)] = []
        var rest = Substring(doctype)
        while let r = rest.range(of: "<!ENTITY") {
            var s = rest[r.upperBound...]
            guard let first = s.first, first.isWhitespace else { rest = s; continue }
            s = s.drop(while: { $0.isWhitespace })
            let name = s.prefix(while: { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." || $0 == "-" })
            guard !name.isEmpty else { rest = s; continue }
            s = s.dropFirst(name.count)
            guard let ws = s.first, ws.isWhitespace else { rest = s; continue }
            s = s.drop(while: { $0.isWhitespace })
            guard let q = s.first, q == "\"" || q == "'" else { rest = s; continue }
            s = s.dropFirst()
            guard let end = s.firstIndex(of: q) else { break }
            out.append((String(name), String(s[..<end])))
            rest = s[s.index(after: end)...]
        }
        return out
    }
}
