import Foundation

public enum XMLMode: String, Sendable, Codable, CaseIterable {
    case xml, plist
}

public enum XMLFormatChoice: String, Sendable, Codable, CaseIterable {
    case auto, xml, plist
}

public enum XMLNodeKind: UInt8, Sendable {
    case document, element, attribute, text, cdata, comment, processingInstruction
}

/// Property list value types.
public enum PlistType: String, Sendable, CaseIterable {
    case string, integer, real, date, data, `true`, `false`, dict, array

    public var isContainer: Bool { self == .dict || self == .array }
}

/// One step of a path to a node.
public enum XMLPathStep: Sendable, Hashable {
    /// Element, text(), comment() or processing-instruction('x'); `index` is 1-based among same-kind siblings.
    case node(base: String, index: Int, multiple: Bool, isElement: Bool)
    case attribute(String)
    case plist(PathSegment)
}

public struct XMLNode: Sendable {
    public var kind: XMLNodeKind
    /// Element/attribute name, PI target; for plist nodes the key (or index as text).
    public var name: String
    /// Text of attributes, text/CDATA/comment/PI nodes and simple elements.
    public var value: String?
    /// For simple elements: the content was CDATA.
    public var isCDATA: Bool = false
    /// Element without content (`<a/>`, `<a></a>`).
    public var isEmpty: Bool = false
    public var parent: Int
    public var children: [Int] = []
    public var depth: Int
    public var line: Int
    /// Source byte range (start of the node to the end of its closing tag).
    public var sourceRange: Range<Int>
    public var prefix: String = ""
    public var namespaceURI: String = ""
    public var step: XMLPathStep?
    public var plistType: PlistType?
    /// Index of the raw element in `XMLTree.rawElements` for serialisation.
    var raw: Int = -1

    public var isContainer: Bool { kind == .document || kind == .element }
}

/// Display tree for XML and property lists: attributes come first as children, elements with only text
/// show the text as their value, whitespace-only text is dropped. Port of `shape`, `plistTree` and `finalize`.
public final class XMLTree: @unchecked Sendable {
    public private(set) var mode: XMLMode = .xml
    public private(set) var nodes: [XMLNode] = []
    public let issues: [ParseIssue]
    public let declaration: XMLDeclarationInfo?
    public let doctype: String
    public let bytes: [UInt8]
    public let lineIndex: LineIndex
    /// The document has a `<plist>` root element (Property List format is available).
    public let hasPlistRoot: Bool
    /// Type of the top plist value (dict or array) in plist mode.
    public private(set) var plistRootType: PlistType?
    public private(set) var maxDepth = 0
    public internal(set) var parseDuration: TimeInterval = 0
    var rawElements: [XMLRawNode] = []
    let rawDocument: XMLRawNode

    public var root: Int { 0 }
    public var isParsed: Bool { issues.isEmpty }

    public static func parse(_ text: String, choice: XMLFormatChoice = .auto) -> XMLTree {
        parse(bytes: Array(text.utf8), choice: choice)
    }

    public static func parse(bytes: [UInt8], choice: XMLFormatChoice = .auto) -> XMLTree {
        let t0 = DispatchTime.now().uptimeNanoseconds
        let r = XMLSourceParser.parse(bytes: bytes)
        let tree = XMLTree(result: r, choice: choice)
        tree.parseDuration = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
        return tree
    }

    init(result r: XMLParseResult, choice: XMLFormatChoice) {
        issues = r.issues
        declaration = r.declaration
        doctype = r.doctype
        bytes = r.bytes
        lineIndex = r.lineIndex
        rawDocument = r.document
        let plistRoot = r.document.children.first { $0.kind == .element && $0.name == "plist" }
        hasPlistRoot = plistRoot != nil
        let wantPlist = choice == .plist || (choice == .auto && plistRoot != nil)
        if wantPlist, let pl = plistRoot, r.issues.isEmpty, buildPlist(pl) {
            mode = .plist
        } else {
            nodes.removeAll()
            rawElements.removeAll()
            maxDepth = 0
            buildXML(r.document)
        }
        elementCount = mode == .plist ? nodes.count - 1 : rawElements.count
    }

    // MARK: XML

    private func buildXML(_ doc: XMLRawNode) {
        var b = XMLBuilder()
        b.nodes.reserveCapacity(bytes.count / 12 + 8)
        b.nodes.append(XMLNode(kind: .document, name: "", value: nil, parent: -1, depth: 0, line: 1, sourceRange: 0..<bytes.count))
        // Document level: everything except text.
        var kids: [Int] = []
        let docKids = doc.children.filter { $0.kind != .text }
        let steps = Self.siblingSteps(docKids)
        for (k, c) in docKids.enumerated() {
            kids.append(b.add(c, parent: 0, depth: 1, step: steps[k]))
        }
        b.nodes[0].children = kids
        nodes = b.nodes
        rawElements = b.raws
        maxDepth = b.maxDepth
    }

    /// Builds the XML display nodes into local arrays (no class property access in the hot loop).
    private struct XMLBuilder {
        var nodes: [XMLNode] = []
        var raws: [XMLRawNode] = []
        var maxDepth = 0

        mutating func add(_ n: XMLRawNode, parent: Int, depth: Int, step: XMLPathStep) -> Int {
            let id = nodes.count
            if depth > maxDepth { maxDepth = depth }
            var node = XMLNode(kind: XMLTree.kind(n.kind), name: n.name, value: nil, parent: parent, depth: depth, line: n.line, sourceRange: n.position..<max(n.position, n.endPosition))
            node.step = step
            node.prefix = n.prefix
            node.namespaceURI = n.namespaceURI
            switch n.kind {
            case .attribute, .comment, .processingInstruction, .cdata:
                node.value = n.value
                nodes.append(node)
                return id
            case .text:
                node.value = XMLTree.collapseWhitespace(n.value)
                nodes.append(node)
                return id
            case .document:
                nodes.append(node)
                return id
            case .element:
                break
            }
            node.raw = raws.count
            raws.append(n)
            var simple = true, hasCDATA = false, count = 0
            var only: XMLRawNode?
            for c in n.children where !(c.kind == .text && XMLTree.isBlank(c.value)) {
                count += 1
                only = c
                if c.kind == .cdata { hasCDATA = true } else if c.kind != .text { simple = false }
            }
            if simple {
                var text: String
                if count == 1, let only {
                    text = only.value
                } else {
                    text = n.children.filter { !($0.kind == .text && XMLTree.isBlank($0.value)) }.map(\.value).joined()
                }
                if !hasCDATA { text = XMLTree.trimWhitespace(text) }
                node.value = count == 0 ? nil : text
                node.isCDATA = hasCDATA
                node.isEmpty = count == 0
            }
            nodes.append(node)
            if n.attributes.isEmpty && simple { return id }
            var kids: [Int] = []
            kids.reserveCapacity(n.attributes.count + (simple ? 0 : count))
            for a in n.attributes { kids.append(add(a, parent: id, depth: depth + 1, step: .attribute(a.name))) }
            if !simple {
                let content = n.children.filter { !($0.kind == .text && XMLTree.isBlank($0.value)) }
                let steps = XMLTree.siblingSteps(content)
                for (k, c) in content.enumerated() { kids.append(add(c, parent: id, depth: depth + 1, step: steps[k])) }
            }
            nodes[id].children = kids
            return id
        }
    }

    /// Steps for a list of siblings: index among same-kind siblings and whether there are several.
    fileprivate static func siblingSteps(_ list: [XMLRawNode]) -> [XMLPathStep] {
        if list.count <= 12 { return smallSiblingSteps(list) }
        // Elements are counted by name, PIs by target; comments and text each share one counter.
        var elements: [String: Int] = [:]
        var pis: [String: Int] = [:]
        var comments = 0, texts = 0
        for n in list {
            switch n.kind {
            case .element: elements[n.name, default: 0] += 1
            case .processingInstruction: pis[n.name, default: 0] += 1
            case .comment: comments += 1
            case .attribute: break
            default: texts += 1
            }
        }
        var seenElements: [String: Int] = [:]
        var seenPIs: [String: Int] = [:]
        var seenComments = 0, seenTexts = 0
        var out: [XMLPathStep] = []
        out.reserveCapacity(list.count)
        for n in list {
            switch n.kind {
            case .attribute:
                out.append(.attribute(n.name))
            case .element:
                let i = (seenElements[n.name] ?? 0) + 1
                seenElements[n.name] = i
                out.append(.node(base: n.name, index: i, multiple: elements[n.name]! > 1, isElement: true))
            case .processingInstruction:
                let i = (seenPIs[n.name] ?? 0) + 1
                seenPIs[n.name] = i
                out.append(.node(base: "processing-instruction('\(n.name)')", index: i, multiple: pis[n.name]! > 1, isElement: false))
            case .comment:
                seenComments += 1
                out.append(.node(base: "comment()", index: seenComments, multiple: comments > 1, isElement: false))
            default:
                seenTexts += 1
                out.append(.node(base: "text()", index: seenTexts, multiple: texts > 1, isElement: false))
            }
        }
        return out
    }

    /// Same as `siblingSteps` for short lists, comparing neighbours directly instead of hashing.
    private static func smallSiblingSteps(_ list: [XMLRawNode]) -> [XMLPathStep] {
        func same(_ a: XMLRawNode, _ b: XMLRawNode) -> Bool {
            switch (a.kind, b.kind) {
            case (.element, .element), (.processingInstruction, .processingInstruction): return a.name == b.name
            case (.comment, .comment): return true
            case (.attribute, _), (_, .attribute), (.element, _), (_, .element), (.processingInstruction, _), (_, .processingInstruction), (.comment, _), (_, .comment): return false
            default: return true
            }
        }
        var out: [XMLPathStep] = []
        out.reserveCapacity(list.count)
        for (i, n) in list.enumerated() {
            if n.kind == .attribute { out.append(.attribute(n.name)); continue }
            var index = 1, total = 1
            for (j, m) in list.enumerated() where j != i && same(n, m) {
                total += 1
                if j < i { index += 1 }
            }
            let base: String
            switch n.kind {
            case .element: base = n.name
            case .comment: base = "comment()"
            case .processingInstruction: base = "processing-instruction('\(n.name)')"
            default: base = "text()"
            }
            out.append(.node(base: base, index: index, multiple: total > 1, isElement: n.kind == .element))
        }
        return out
    }

    static func kind(_ k: XMLRawNode.Kind) -> XMLNodeKind {
        switch k {
        case .document: .document
        case .element: .element
        case .attribute: .attribute
        case .text: .text
        case .cdata: .cdata
        case .comment: .comment
        case .processingInstruction: .processingInstruction
        }
    }

    static func isBlank(_ s: String) -> Bool {
        s.utf8.allSatisfy { $0 == 0x20 || $0 == 0x0A || $0 == 0x09 || $0 == 0x0D }
    }

    /// Trims XML whitespace (space, tab, CR, LF) from both ends; returns `s` itself when there is none.
    static func trimWhitespace(_ s: String) -> String {
        let u = s.utf8
        guard let f = u.first, let l = u.last else { return s }
        let ws: (UInt8) -> Bool = { $0 == 0x20 || $0 == 0x0A || $0 == 0x09 || $0 == 0x0D }
        if !ws(f) && !ws(l) { return s }
        guard let a = u.firstIndex(where: { !ws($0) }), let b = u.lastIndex(where: { !ws($0) }) else { return "" }
        return String(s[a...b])
    }

    public static func collapseWhitespace(_ s: String) -> String {
        var needs = false
        var prevSpace = true
        for c in s.utf8 {
            let w = c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D
            if w && (prevSpace || c != 0x20) { needs = true; break }
            prevSpace = w
        }
        if !needs && !prevSpace { return s }
        return s.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }).joined(separator: " ")
    }

    // MARK: Plist

    private func buildPlist(_ pl: XMLRawNode) -> Bool {
        let els = { (n: XMLRawNode) in n.children.filter { $0.kind == .element } }
        guard let top = els(pl).first else { return false }
        nodes.append(XMLNode(kind: .document, name: "", value: nil, parent: -1, depth: 0, line: 1, sourceRange: 0..<bytes.count))

        func text(_ e: XMLRawNode) -> String {
            e.children.filter { $0.kind == .text || $0.kind == .cdata }.map(\.value).joined()
        }
        func add(_ e: XMLRawNode, key: PathSegment, parent: Int, depth: Int) -> Int {
            let type = PlistType(rawValue: e.name) ?? .string
            let id = nodes.count
            if depth > maxDepth { maxDepth = depth }
            var node = XMLNode(kind: .element, name: key.description, value: nil, parent: parent, depth: depth, line: e.line, sourceRange: e.position..<max(e.position, e.endPosition))
            node.step = .plist(key)
            node.plistType = type
            node.raw = rawElements.count
            rawElements.append(e)
            switch type {
            case .true: node.value = "true"
            case .false: node.value = "false"
            case .data: node.value = text(e).filter { !$0.isWhitespace }
            case .dict, .array: break
            default: node.value = text(e)
            }
            nodes.append(node)
            nodes[id].children = children(of: e, type: type, parent: id, depth: depth + 1)
            return id
        }
        func children(of e: XMLRawNode, type: PlistType, parent: Int, depth: Int) -> [Int] {
            var kids: [Int] = []
            let ch = els(e)
            if type == .dict {
                var i = 0
                while i < ch.count {
                    if ch[i].name == "key", i + 1 < ch.count {
                        kids.append(add(ch[i + 1], key: .key(text(ch[i]).trimmingCharacters(in: .whitespacesAndNewlines)), parent: parent, depth: depth))
                        i += 2
                    } else {
                        i += 1
                    }
                }
            } else if type == .array {
                for (k, c) in ch.enumerated() { kids.append(add(c, key: .index(k), parent: parent, depth: depth)) }
            }
            return kids
        }
        let rootType = PlistType(rawValue: top.name) ?? .string
        plistRootType = rootType
        if rootType.isContainer {
            nodes[0].plistType = rootType
            nodes[0].raw = rawElements.count
            rawElements.append(top)
            nodes[0].children = children(of: top, type: rootType, parent: 0, depth: 1)
        } else {
            nodes[0].children = [add(top, key: .key(""), parent: 0, depth: 1)]
        }
        return true
    }

    // MARK: Access

    public var nodeCount: Int { nodes.count }
    public func node(_ id: Int) -> XMLNode { nodes[id] }
    /// Node kind without copying the node.
    public func kind(_ id: Int) -> XMLNodeKind { nodes[id].kind }
    /// Node name without copying the node.
    public func name(_ id: Int) -> String { nodes[id].name }
    /// Plist type without copying the node.
    public func plistType(_ id: Int) -> PlistType? { nodes[id].plistType }
    /// True when the node has at least one element child.
    public func hasElementChildren(_ id: Int) -> Bool { nodes[id].children.contains { nodes[$0].kind == .element } }
    public func children(_ id: Int) -> [Int] { nodes[id].children }
    public func parent(_ id: Int) -> Int? { nodes[id].parent < 0 ? nil : nodes[id].parent }

    public func isAncestor(_ a: Int, of id: Int) -> Bool {
        var p = nodes[id].parent
        while p >= 0 {
            if p == a { return true }
            p = nodes[p].parent
        }
        return false
    }

    public func path(_ id: Int) -> [XMLPathStep] {
        var out: [XMLPathStep] = []
        var cur = id
        while let s = nodes[cur].step {
            out.append(s)
            cur = nodes[cur].parent
            if cur < 0 { break }
        }
        return out.reversed()
    }

    /// Value shown in the row; line breaks become ⏎.
    public func displayValue(_ id: Int) -> String {
        guard let v = nodes[id].value, !nodes[id].isEmpty else { return "" }
        return v.replacingOccurrences(of: "\n", with: "⏎")
    }

    /// Name shown in the row: `@id` for attributes, the key or index in plist mode.
    public func displayName(_ id: Int) -> String {
        let n = nodes[id]
        switch n.kind {
        case .attribute: return "@" + n.name
        case .text: return "#text"
        case .cdata: return "#cdata"
        case .comment: return "#comment"
        case .processingInstruction: return "?" + n.name
        default: return n.name
        }
    }

    /// Element count (XML) or value count (plist) for the subtitle.
    public private(set) var elementCount = 0

    /// The raw element behind a node, for serialising.
    func rawElement(_ id: Int) -> XMLRawNode? {
        let r = nodes[id].raw
        return r >= 0 ? rawElements[r] : nil
    }
}
