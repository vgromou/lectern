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
    }

    // MARK: XML

    private func buildXML(_ doc: XMLRawNode) {
        nodes.reserveCapacity(bytes.count / 24 + 8)
        nodes.append(XMLNode(kind: .document, name: "", value: nil, parent: -1, depth: 0, line: 1, sourceRange: 0..<bytes.count))
        // Document level: everything except text.
        var kids: [Int] = []
        let docKids = doc.children.filter { $0.kind != .text }
        let steps = Self.siblingSteps(docKids)
        for (k, c) in docKids.enumerated() {
            kids.append(addXML(c, parent: 0, depth: 1, step: steps[k]))
        }
        nodes[0].children = kids
    }

    /// Steps for a list of siblings: index among same-kind siblings and whether there are several.
    private static func siblingSteps(_ list: [XMLRawNode]) -> [XMLPathStep] {
        var counts: [String: Int] = [:]
        func key(_ n: XMLRawNode) -> String {
            switch n.kind {
            case .element: "e:" + n.name
            case .comment: "c"
            case .processingInstruction: "p:" + n.name
            case .attribute: "a:" + n.name
            default: "t"
            }
        }
        for n in list { counts[key(n), default: 0] += 1 }
        var seen: [String: Int] = [:]
        return list.map { n in
            if n.kind == .attribute { return .attribute(n.name) }
            let k = key(n)
            seen[k, default: 0] += 1
            let base: String
            switch n.kind {
            case .element: base = n.name
            case .comment: base = "comment()"
            case .processingInstruction: base = "processing-instruction('\(n.name)')"
            default: base = "text()"
            }
            return .node(base: base, index: seen[k]!, multiple: counts[k]! > 1, isElement: n.kind == .element)
        }
    }

    private func addXML(_ n: XMLRawNode, parent: Int, depth: Int, step: XMLPathStep) -> Int {
        let id = nodes.count
        if depth > maxDepth { maxDepth = depth }
        var node = XMLNode(kind: Self.kind(n.kind), name: n.name, value: nil, parent: parent, depth: depth, line: n.line, sourceRange: n.position..<max(n.position, n.endPosition))
        node.step = step
        node.prefix = n.prefix
        node.namespaceURI = n.namespaceURI
        switch n.kind {
        case .attribute, .comment, .processingInstruction, .cdata:
            node.value = n.value
            nodes.append(node)
            return id
        case .text:
            node.value = Self.collapseWhitespace(n.value)
            nodes.append(node)
            return id
        case .element:
            node.raw = rawElements.count
            rawElements.append(n)
            nodes.append(node)
            let content = n.children.filter { !($0.kind == .text && Self.isBlank($0.value)) }
            let simple = content.allSatisfy { $0.kind == .text || $0.kind == .cdata }
            var kids: [Int] = []
            if simple {
                let hasCDATA = content.contains { $0.kind == .cdata }
                var text = content.map(\.value).joined()
                if !hasCDATA { text = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                nodes[id].value = content.isEmpty ? nil : text
                nodes[id].isCDATA = hasCDATA
                nodes[id].isEmpty = content.isEmpty
                for a in n.attributes { kids.append(addXML(a, parent: id, depth: depth + 1, step: .attribute(a.name))) }
            } else {
                let all = n.attributes + content
                let steps = Self.siblingSteps(content)
                for a in n.attributes { kids.append(addXML(a, parent: id, depth: depth + 1, step: .attribute(a.name))) }
                for (k, c) in content.enumerated() { kids.append(addXML(c, parent: id, depth: depth + 1, step: steps[k])) }
                _ = all
            }
            nodes[id].children = kids
            return id
        case .document:
            nodes.append(node)
            return id
        }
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

    public static func collapseWhitespace(_ s: String) -> String {
        s.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }).joined(separator: " ")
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
    public var elementCount: Int {
        if mode == .plist { return nodes.count - 1 }
        return nodes.reduce(0) { $0 + ($1.kind == .element ? 1 : 0) }
    }

    /// The raw element behind a node, for serialising.
    func rawElement(_ id: Int) -> XMLRawNode? {
        let r = nodes[id].raw
        return r >= 0 ? rawElements[r] : nil
    }
}
