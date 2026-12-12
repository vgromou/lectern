import Foundation

/// How a YAML scalar is written in the file.
public enum YAMLScalarStyle: UInt8, Sendable {
    case plain, singleQuoted, doubleQuoted, literal, folded, none
}

/// YAML facts about one tree node, kept next to the JSON-shaped arena of a `JSONDocument` in YAML mode.
public struct YAMLNodeInfo: Sendable {
    /// UTF-8 byte range in the YAML source: from the key (for mapping members) or the value to the end of the value.
    public var start: Int32
    public var end: Int32
    /// `&name` on this node.
    public var anchor: String?
    /// The node is `*name`: its content is a copy of the node with that anchor.
    public var alias: String?
    /// `!tag` as written.
    public var tag: String?
    /// Comment lines right above the node, without `#`.
    public var comment: String?
    /// The comment after the node on its line, without `#`.
    public var lineComment: String?
    public var style: YAMLScalarStyle
}

/// The YAML side of a `JSONDocument` opened in YAML mode: the source and what the JSON arena can't hold.
public final class YAMLSource: Sendable {
    public let bytes: [UInt8]
    public let lineIndex: LineIndex
    /// Indexed by node id of the document.
    public let info: [YAMLNodeInfo]
    /// Documents in the stream. With more than one, the root is a list of the documents.
    public let documentCount: Int
    /// Aliases (`*name`) in the file.
    public let aliasCount: Int

    init(bytes: [UInt8], lineIndex: LineIndex, info: [YAMLNodeInfo], documentCount: Int, aliasCount: Int) {
        self.bytes = bytes
        self.lineIndex = lineIndex
        self.info = info
        self.documentCount = documentCount
        self.aliasCount = aliasCount
    }
}

/// YAML 1.2 reader. Builds the same node arena as JSON (mappings are objects, sequences arrays, scalars
/// resolved with the core schema), so the JSON tree, paths, search and inspector work unchanged. Aliases are
/// expanded into copies of their anchored node and marked; comments, anchors, tags and source positions are
/// kept in `JSONDocument.yaml`. Errors are collected per line where the parser can recover.
public enum YAMLParser {
    static let maxDepth = 256

    public static func parse(_ text: String) -> JSONDocument {
        parse(bytes: Array(text.utf8))
    }

    public static func parse(bytes: [UInt8]) -> JSONDocument {
        let lines = LineIndex(bytes: bytes)
        var core = Core(bytes: bytes, lines: lines)
        let docs = core.parseStream()
        if !core.errors.isEmpty {
            var builder = IssueBuilder(bytes: bytes, lines: lines)
            var seen = Set<String>()
            for e in core.errors.sorted(by: { $0.offset < $1.offset }) {
                let line = lines.line(ofByte: min(e.offset, max(0, bytes.count - 1)))
                guard seen.insert("\(line)|\(e.kind.code)").inserted else { continue }
                builder.add(e.kind, at: e.offset, byteLength: e.length)
            }
            let source = YAMLSource(bytes: bytes, lineIndex: lines, info: [], documentCount: docs.count, aliasCount: 0)
            return JSONDocument(bytes: [], mode: .yaml, nodes: [], childIDs: [], issues: builder.issues, lineIndex: lines, maxDepth: 0, hasComments: core.hasComments, yaml: source)
        }
        var flat = Flattener(y: core.nodes, source: bytes)
        flat.run(docs)
        let source = YAMLSource(bytes: bytes, lineIndex: lines, info: flat.info, documentCount: docs.count, aliasCount: core.aliasCount)
        return JSONDocument(bytes: flat.out, mode: .yaml, nodes: flat.nodes, childIDs: flat.childIDs, issues: [], lineIndex: LineIndex(bytes: flat.out), maxDepth: flat.maxDepth, hasComments: core.hasComments, yaml: source)
    }

    // MARK: - Parse tree

    struct YNode {
        enum Kind: UInt8 { case scalar, mapping, sequence, alias }
        var kind: Kind
        var start: Int
        var end: Int
        var value = ""
        var style = YAMLScalarStyle.plain
        var tag: String?
        var anchor: String?
        var alias: String?
        var target = -1
        /// Mapping: key, value, key, value…; sequence: items.
        var children: [Int] = []
        /// Mapping: where each member (its key) starts.
        var memberStarts: [Int] = []
        var comment: String?
        var lineComment: String?
    }

    struct YError: Error {
        var kind: IssueKind
        var offset: Int
        var length = 1
    }

    /// Where a node sits: what may start on the same line.
    enum Context { case document, mappingValue, sequenceItem, explicitKey }

    // MARK: - Core

    struct Core {
        let b: [UInt8]
        let n: Int
        let lines: LineIndex
        var i = 0
        var nodes: [YNode] = []
        var anchors: [String: Int] = [:]
        var errors: [YError] = []
        var pending: [String] = []
        var depth = 0
        var hasComments = false
        var aliasCount = 0
        var lastTabLine = -1
        /// Indentation of the block collection around the current quoted scalar or flow collection.
        var blockLimit = Int.min

        init(bytes: [UInt8], lines: LineIndex) {
            b = bytes
            n = bytes.count
            self.lines = lines
            nodes.reserveCapacity(max(16, bytes.count / 16))
        }

        // MARK: Characters

        @inline(__always) func at(_ k: Int) -> UInt8 { k >= 0 && k < n ? b[k] : 0 }
        @inline(__always) func isBreak(_ c: UInt8) -> Bool { c == 0x0A || c == 0x0D }
        @inline(__always) func isBlank(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 }
        /// Space, tab, line break or the end of the text.
        @inline(__always) func isWS(_ k: Int) -> Bool { k >= n || isBlank(b[k]) || isBreak(b[k]) }
        @inline(__always) func isFlowIndicator(_ c: UInt8) -> Bool { c == 0x2C || c == 0x5B || c == 0x5D || c == 0x7B || c == 0x7D }

        func lineStart(_ k: Int) -> Int { lines.lineStarts[lines.line(ofByte: k) - 1] }
        func column(_ k: Int) -> Int { k - lineStart(k) }
        /// Only spaces and tabs before `k` on its line.
        func isFirstOnLine(_ k: Int) -> Bool {
            var j = k - 1
            while j >= 0, isBlank(b[j]) { j -= 1 }
            return j < 0 || b[j] == 0x0A || b[j] == 0x0D
        }
        /// `---` or `...` at the start of a line.
        func isDocMarker(_ k: Int) -> Bool {
            guard k + 2 < n, k == 0 || b[k - 1] == 0x0A else { return false }
            let c = b[k]
            return (c == 0x2D || c == 0x2E) && b[k + 1] == c && b[k + 2] == c && isWS(k + 3)
        }
        func lineEnd(_ k: Int) -> Int {
            var j = k
            while j < n, !isBreak(b[j]) { j += 1 }
            return j
        }
        /// At a line break, the end, or a comment.
        func atLineEnd() -> Bool {
            i >= n || isBreak(b[i]) || (b[i] == 0x23 && (i == 0 || isWS(i - 1)))
        }

        mutating func skipBlanks() {
            while i < n, isBlank(b[i]) { i += 1 }
        }

        mutating func skipBreak() {
            if i < n, b[i] == 0x0D { i += 1 }
            if i < n, b[i] == 0x0A { i += 1 }
        }

        mutating func skipRestOfLine() {
            i = lineEnd(i)
        }

        /// Text of a `#` comment at `i`, moving to the end of the line.
        mutating func readComment() -> String {
            let s = i + 1
            skipRestOfLine()
            hasComments = true
            var e = i
            while e > s, isBlank(b[e - 1]) { e -= 1 }
            var t = b.string(s..<e)
            if t.hasPrefix(" ") { t.removeFirst() }
            return t
        }

        /// A comment after the content on the current line.
        mutating func takeLineComment() -> String? {
            skipBlanks()
            guard i < n, b[i] == 0x23 else { return nil }
            return readComment()
        }

        /// Takes a trailing comment; anything else left on the line is an error.
        mutating func finishLine() throws -> String? {
            let c = takeLineComment()
            if i < n, !isBreak(b[i]) {
                throw YError(kind: .yamlUnexpectedContent, offset: i, length: lineEnd(i) - i)
            }
            return c
        }

        /// Moves to the next content, across blank lines and comment lines (kept for the next node).
        mutating func skipToContent() {
            while i < n {
                let c = b[i]
                if c == 0x20 || c == 0x09 || isBreak(c) { i += 1; continue }
                if c == 0x23 { pending.append(readComment()); continue }
                if c == 0xEF, i + 2 < n, b[i + 1] == 0xBB, b[i + 2] == 0xBF { i += 3; continue }
                break
            }
            guard i < n, isFirstOnLine(i) else { return }
            let ls = lineStart(i)
            if ls < i, b[ls..<i].contains(0x09) {
                let line = lines.line(ofByte: i)
                if line != lastTabLine {
                    lastTabLine = line
                    errors.append(YError(kind: .yamlTabIndentation, offset: ls, length: i - ls))
                }
            }
        }

        mutating func takePending() -> String? {
            guard !pending.isEmpty else { return nil }
            defer { pending.removeAll() }
            return pending.joined(separator: "\n")
        }

        /// Skips lines that belong to a broken entry: up to the next line indented `indent` or less.
        mutating func recover(toIndent indent: Int) {
            skipRestOfLine()
            while i < n {
                skipToContent()
                if i >= n || isDocMarker(i) { break }
                if column(i) <= indent { break }
                skipRestOfLine()
            }
            pending.removeAll()
        }

        mutating func add(_ node: YNode) -> Int {
            nodes.append(node)
            return nodes.count - 1
        }

        mutating func nullNode(at k: Int) -> Int {
            add(YNode(kind: .scalar, start: k, end: k, style: .none))
        }

        static func joined(_ a: String?, _ b: String?) -> String? {
            switch (a, b) {
            case (nil, nil): nil
            case (let x?, nil): x
            case (nil, let y?): y
            case (let x?, let y?): x + "\n" + y
            }
        }

        /// Comment lines above a node.
        mutating func addLeading(_ c: String?, to id: Int) {
            guard let c else { return }
            nodes[id].comment = Self.joined(c, nodes[id].comment)
        }

        /// A comment after the node on its line (or after its `key:` / `-` / properties).
        mutating func addLineComment(_ c: String?, to id: Int) {
            guard let c else { return }
            nodes[id].lineComment = Self.joined(nodes[id].lineComment, c)
        }

        // MARK: Stream

        mutating func parseStream() -> [Int] {
            var docs: [Int] = []
            while true {
                skipToContent()
                guard i < n else { break }
                if b[i] == 0x25, isFirstOnLine(i), column(i) == 0 {
                    // %YAML and %TAG directives.
                    skipRestOfLine()
                    pending.removeAll()
                    continue
                }
                if isDocMarker(i), b[i] == 0x2E {
                    i += 3
                    _ = takeLineComment()
                    if i < n, !isBreak(b[i]) {
                        errors.append(YError(kind: .yamlUnexpectedContent, offset: i, length: lineEnd(i) - i))
                        skipRestOfLine()
                    }
                    continue
                }
                let docStart = i
                var explicit = false
                if isDocMarker(i) {
                    i += 3
                    explicit = true
                }
                do {
                    var inline = false
                    if explicit {
                        skipBlanks()
                        if atLineEnd() {
                            if let c = takeLineComment() { pending.append(c) }
                            skipToContent()
                        } else {
                            inline = true
                        }
                    }
                    if i >= n || isDocMarker(i) || (b[i] == 0x25 && column(i) == 0) {
                        docs.append(nullNode(at: docStart))
                        continue
                    }
                    let root = try parseNode(parent: -1, context: .document, inline: inline)
                    docs.append(root)
                    skipToContent()
                    if i < n, !isDocMarker(i) {
                        let kind: IssueKind = isFirstOnLine(i) ? .yamlBadIndentation : .yamlUnexpectedContent
                        throw YError(kind: kind, offset: i, length: lineEnd(i) - i)
                    }
                    pending.removeAll()
                } catch let e as YError {
                    errors.append(e)
                    skipToNextDocument()
                } catch {
                    skipToNextDocument()
                }
            }
            return docs
        }

        mutating func skipToNextDocument() {
            skipRestOfLine()
            while i < n {
                skipBreak()
                if i < n, isDocMarker(i) { break }
                skipRestOfLine()
            }
            pending.removeAll()
        }

        // MARK: Block nodes

        /// Parses a node at `i`. `parent` is the indentation of the collection it belongs to (−1 at the top);
        /// `inline` is true when the node starts after `key: `, `- ` or `--- ` on the same line.
        mutating func parseNode(parent p: Int, context: Context, inline: Bool) throws -> Int {
            depth += 1
            defer { depth -= 1 }
            if depth > YAMLParser.maxDepth { throw YError(kind: .yamlTooDeep, offset: i) }
            let start = i
            var anchor: String?
            var tag: String?
            while i < n {
                if b[i] == 0x26 { anchor = try readName(); skipBlanks(); continue }
                if b[i] == 0x21 { tag = readTag(flow: false); skipBlanks(); continue }
                break
            }
            var id: Int
            if anchor != nil || tag != nil, !atLineEnd(), context != .mappingValue || !inline, keyColon(i) != nil {
                // `&a key: value`: the properties belong to the first key, not to the mapping.
                i = start
                return try parseBlockMapping(indent: column(start))
            }
            if (anchor != nil || tag != nil) && atLineEnd() {
                // Properties alone on the line: the content is on the next lines, or the node is empty.
                let c = takeLineComment()
                let propsEnd = i
                skipToContent()
                let col = i < n ? column(i) : -1
                let seqHere = i < n && b[i] == 0x2D && isWS(i + 1) && col == p && context == .mappingValue
                if i < n, !isDocMarker(i), col > p || seqHere {
                    id = try parseNode(parent: p, context: context, inline: false)
                } else {
                    id = add(YNode(kind: .scalar, start: start, end: propsEnd, style: .plain))
                }
                addLineComment(c, to: id)
            } else {
                id = try parseContent(parent: p, context: context, inline: inline || (anchor != nil || tag != nil))
            }
            if let tag { nodes[id].tag = tag }
            if let anchor {
                nodes[id].anchor = anchor
                anchors[anchor] = id
            }
            nodes[id].start = min(nodes[id].start, start)
            return id
        }

        private mutating func parseContent(parent p: Int, context: Context, inline: Bool) throws -> Int {
            guard i < n else { return nullNode(at: i) }
            blockLimit = p
            let col = column(i)
            let c = b[i]
            let blockNotAllowed = inline && context == .mappingValue
            switch c {
            case 0x2A: // *
                let id = try parseAlias()
                if implicitKeyAhead(i) {
                    throw YError(kind: .yamlKeyNotAllowed, offset: nodes[id].start, length: i - nodes[id].start)
                }
                addLineComment(try finishLine(), to: id)
                return id
            case 0x2D where isWS(i + 1): // -
                if blockNotAllowed { throw YError(kind: .yamlListNotAllowed, offset: i) }
                return try parseBlockSequence(indent: col)
            case 0x3F where isWS(i + 1): // ?
                if blockNotAllowed { throw YError(kind: .yamlKeyNotAllowed, offset: i) }
                return try parseBlockMapping(indent: col)
            case 0x7C, 0x3E: // | >
                return try parseBlockScalar(parent: p)
            case 0x5B, 0x7B: // [ {
                let id = try parseFlowCollection()
                skipBlanks()
                if i < n, b[i] == 0x3A, isWS(i + 1) {
                    throw YError(kind: .yamlComplexKey, offset: nodes[id].start, length: i - nodes[id].start)
                }
                addLineComment(try finishLine(), to: id)
                return id
            default:
                if implicitKeyAhead(i) {
                    if blockNotAllowed {
                        throw YError(kind: .yamlKeyNotAllowed, offset: keyColon(i) ?? i)
                    }
                    return try parseBlockMapping(indent: col)
                }
                if c == 0x22 || c == 0x27 {
                    let id = try parseQuoted()
                    addLineComment(try finishLine(), to: id)
                    return id
                }
                return try parsePlain(parent: p)
            }
        }

        /// Inside an unclosed quote or bracket, a line at `k` that starts a block key or list item no deeper than
        /// the surrounding collection: the quote or bracket was left open. (Valid files never have one there.)
        func startsBlockEntry(_ k: Int) -> Bool {
            guard k < n, blockLimit >= 0, column(k) <= blockLimit, isFirstOnLine(k) else { return false }
            let c = b[k]
            if c == 0x2D { return isWS(k + 1) }
            if c == 0x22 || c == 0x27 || isFlowIndicator(c) { return false }
            return keyColon(k) != nil
        }

        /// A `key:` starts at `k` on this line (plain or quoted key, followed by `: ` or `:` at the end of the line).
        func implicitKeyAhead(_ k: Int) -> Bool { keyColon(k) != nil }

        func keyColon(_ k: Int) -> Int? {
            guard k < n else { return nil }
            var j = k
            let c = b[k]
            if c == 0x22 || c == 0x27 {
                j += 1
                while j < n, !isBreak(b[j]) {
                    if c == 0x22, b[j] == 0x5C { j += 2; continue }
                    if b[j] == c {
                        if c == 0x27, j + 1 < n, b[j + 1] == 0x27 { j += 2; continue }
                        break
                    }
                    j += 1
                }
                guard j < n, b[j] == c else { return nil }
                j += 1
                while j < n, isBlank(b[j]) { j += 1 }
                return j < n && b[j] == 0x3A && isWS(j + 1) ? j : nil
            }
            if c == 0x5B || c == 0x7B || c == 0x23 || c == 0x7C || c == 0x3E { return nil }
            if c == 0x2A { // *alias as a key
                j += 1
                while j < n, !isWS(j), !isFlowIndicator(b[j]) { j += 1 }
                while j < n, isBlank(b[j]) { j += 1 }
                return j < n && b[j] == 0x3A && isWS(j + 1) ? j : nil
            }
            while j < n, !isBreak(b[j]) {
                if b[j] == 0x3A, isWS(j + 1) { return j }
                if b[j] == 0x23, j > k, isBlank(b[j - 1]) { return nil }
                j += 1
            }
            return nil
        }

        mutating func parseBlockMapping(indent m: Int) throws -> Int {
            let id = add(YNode(kind: .mapping, start: i, end: i))
            var kids: [Int] = []
            var starts: [Int] = []
            while true {
                let leading = takePending()
                let memberStart = i
                do {
                    let key: Int
                    var value: Int?
                    if b[i] == 0x3F, isWS(i + 1) {
                        // Explicit key: `? key` then `: value` on its own line.
                        i += 1
                        skipBlanks()
                        if atLineEnd() {
                            _ = takeLineComment()
                            skipToContent()
                            if i < n, !isDocMarker(i), column(i) > m {
                                key = try parseNode(parent: m, context: .explicitKey, inline: false)
                            } else {
                                key = nullNode(at: memberStart)
                            }
                        } else {
                            key = try parseNode(parent: m, context: .explicitKey, inline: true)
                        }
                        skipToContent()
                        if i < n, column(i) == m, b[i] == 0x3A, isWS(i + 1) {
                            i += 1
                        } else {
                            value = nullNode(at: nodes[key].end)
                        }
                    } else {
                        key = try parseKey()
                        skipBlanks()
                        guard i < n, b[i] == 0x3A else { throw YError(kind: .missingColon, offset: i) }
                        i += 1
                    }
                    if value == nil {
                        skipBlanks()
                        if atLineEnd() {
                            let c = takeLineComment()
                            let after = i
                            skipToContent()
                            if i < n, !isDocMarker(i), column(i) > m || (column(i) == m && b[i] == 0x2D && isWS(i + 1)) {
                                value = try parseNode(parent: m, context: .mappingValue, inline: false)
                            } else {
                                value = nullNode(at: after)
                            }
                            addLineComment(c, to: value!)
                        } else {
                            value = try parseNode(parent: m, context: .mappingValue, inline: true)
                        }
                    }
                    addLeading(leading, to: value!)
                    kids.append(key)
                    kids.append(value!)
                    starts.append(memberStart)
                    nodes[id].end = max(nodes[id].end, nodes[value!].end)
                } catch let e as YError {
                    errors.append(e)
                    recover(toIndent: m)
                }
                if !nextMember(indent: m) { break }
            }
            nodes[id].children = kids
            nodes[id].memberStarts = starts
            return id
        }

        /// Moves to the next key of a mapping at indentation `m`; false when the mapping ends.
        /// Lines indented deeper, or list items at `m`, are errors and are skipped.
        mutating func nextMember(indent m: Int) -> Bool {
            while true {
                skipToContent()
                if i >= n || isDocMarker(i) { return false }
                let col = column(i)
                if col < m { return false }
                if col > m || !isFirstOnLine(i) {
                    errors.append(YError(kind: .yamlBadIndentation, offset: i, length: lineEnd(i) - i))
                    checkStray(indent: m)
                    continue
                }
                if b[i] == 0x2D, isWS(i + 1) {
                    errors.append(YError(kind: .yamlListNotAllowed, offset: i))
                    recover(toIndent: m)
                    continue
                }
                return true
            }
        }

        /// Moves to the next `-` of a sequence at indentation `m`; false when the sequence ends.
        mutating func nextItem(indent m: Int) -> Bool {
            while true {
                skipToContent()
                if i >= n || isDocMarker(i) { return false }
                let col = column(i)
                if col == m, b[i] == 0x2D, isWS(i + 1), isFirstOnLine(i) { return true }
                if col <= m { return false }
                errors.append(YError(kind: .yamlBadIndentation, offset: i, length: lineEnd(i) - i))
                checkStray(indent: m)
            }
        }

        /// Reads a block indented too deep on its own (its result is dropped), so errors inside it are listed too.
        mutating func checkStray(indent m: Int) {
            let before = i
            if isFirstOnLine(i) {
                do {
                    _ = try parseNode(parent: m, context: .document, inline: false)
                } catch let e as YError {
                    errors.append(e)
                    recover(toIndent: m)
                } catch {
                    recover(toIndent: m)
                }
            }
            if i <= before { recover(toIndent: m) }
            pending.removeAll()
        }

        /// A key on one line: plain, quoted or an alias, with optional `&anchor` and `!tag`.
        mutating func parseKey() throws -> Int {
            let s = i
            var anchor: String?
            var tag: String?
            while i < n {
                if b[i] == 0x26 { anchor = try readName(); skipBlanks(); continue }
                if b[i] == 0x21 { tag = readTag(flow: false); skipBlanks(); continue }
                break
            }
            guard anchor != nil || tag != nil else { return try parseKeyContent() }
            if i < n, b[i] == 0x3A, isWS(i + 1) {
                let id = add(YNode(kind: .scalar, start: s, end: s, style: .none))
                nodes[id].tag = tag
                return id
            }
            let id = try parseKeyContent()
            if let tag { nodes[id].tag = tag }
            if let anchor { nodes[id].anchor = anchor; anchors[anchor] = id }
            nodes[id].start = s
            return id
        }

        mutating func parseKeyContent() throws -> Int {
            let s = i
            let c = b[i]
            if c == 0x22 || c == 0x27 {
                let end = lineEnd(i)
                let id = try parseQuoted()
                if i > end { throw YError(kind: .yamlMultilineKey, offset: s, length: end - s) }
                return id
            }
            if c == 0x2A { return try parseAlias() }
            if c == 0x40 || c == 0x60 { throw YError(kind: .yamlReservedIndicator(String(UnicodeScalar(c))), offset: i) }
            while i < n, !isBreak(b[i]) {
                if b[i] == 0x3A, isWS(i + 1) { break }
                if b[i] == 0x23, i > s, isBlank(b[i - 1]) { break }
                i += 1
            }
            var e = i
            while e > s, isBlank(b[e - 1]) { e -= 1 }
            if i >= n || b[i] != 0x3A {
                throw YError(kind: .missingColon, offset: e, length: 1)
            }
            return add(YNode(kind: .scalar, start: s, end: e, value: b.string(s..<e), style: .plain))
        }

        mutating func parseBlockSequence(indent m: Int) throws -> Int {
            let id = add(YNode(kind: .sequence, start: i, end: i))
            var kids: [Int] = []
            while true {
                let leading = takePending()
                let dash = i
                do {
                    i += 1
                    skipBlanks()
                    let item: Int
                    if atLineEnd() {
                        let c = takeLineComment()
                        skipToContent()
                        if i < n, !isDocMarker(i), column(i) > m {
                            item = try parseNode(parent: m, context: .sequenceItem, inline: false)
                        } else {
                            item = nullNode(at: dash + 1)
                        }
                        addLineComment(c, to: item)
                    } else {
                        item = try parseNode(parent: m, context: .sequenceItem, inline: true)
                    }
                    addLeading(leading, to: item)
                    nodes[item].start = min(nodes[item].start, dash)
                    kids.append(item)
                    nodes[id].end = max(nodes[id].end, nodes[item].end)
                } catch let e as YError {
                    errors.append(e)
                    recover(toIndent: m)
                }
                if !nextItem(indent: m) { break }
            }
            nodes[id].children = kids
            return id
        }

        // MARK: Scalars

        /// A plain scalar in block context; it can go on over lines indented more than `p`.
        mutating func parsePlain(parent p: Int) throws -> Int {
            let s = i
            let c = b[i]
            if c == 0x40 || c == 0x60 || c == 0x25 || ((c == 0x2C || c == 0x5D || c == 0x7D)) {
                throw YError(kind: .yamlReservedIndicator(String(UnicodeScalar(c))), offset: i)
            }
            var text: [UInt8] = []
            var end = s
            let first = plainSegment()
            text.append(contentsOf: b[first])
            end = first.upperBound
            var lineOfLast = s
            while i < n, isBreak(b[i]) {
                let save = i
                var j = i
                var empties = 0
                var next = -1
                while j < n {
                    if b[j] == 0x0D { j += 1 }
                    if j < n, b[j] == 0x0A { j += 1 }
                    let ls = j
                    while j < n, isBlank(b[j]) { j += 1 }
                    if j >= n { break }
                    if isBreak(b[j]) { empties += 1; continue }
                    // A `key:` on the next line is not part of the scalar: the mapping reports it as indented too far.
                    if b[j] == 0x23 || isDocMarker(ls) || j - ls <= p || keyColon(j) != nil { break }
                    if ls < j, b[ls..<j].contains(0x09) {
                        // A tab in the indentation of a continuation line: leave it to the caller.
                        break
                    }
                    next = j
                    break
                }
                guard next >= 0 else { i = save; break }
                i = next
                lineOfLast = next
                let r = plainSegment()
                if empties == 0 { text.append(0x20) } else { text.append(contentsOf: repeatElement(0x0A, count: empties)) }
                text.append(contentsOf: b[r])
                end = r.upperBound
            }
            if i < n, b[i] == 0x3A, isWS(i + 1) {
                // `a: b: c` on one line; a `key:` on a following line is a key indented too far.
                if lineOfLast == s { throw YError(kind: .yamlKeyNotAllowed, offset: i) }
                throw YError(kind: .yamlBadIndentation, offset: lineOfLast, length: lineEnd(lineOfLast) - lineOfLast)
            }
            let id = add(YNode(kind: .scalar, start: s, end: end, value: String(decoding: text, as: UTF8.self), style: .plain))
            addLineComment(try finishLine(), to: id)
            return id
        }

        /// One line of a block plain scalar from `i`: up to `: `, ` #` or the line break, without trailing blanks.
        mutating func plainSegment() -> Range<Int> {
            let st = i
            while i < n {
                let c = b[i]
                if isBreak(c) { break }
                if c == 0x3A, isWS(i + 1) { break }
                if c == 0x23, i > st, isBlank(b[i - 1]) { break }
                i += 1
            }
            var e = i
            while e > st, isBlank(b[e - 1]) { e -= 1 }
            return st..<e
        }

        /// A single- or double-quoted scalar at `i`; folds line breaks like YAML does.
        mutating func parseQuoted() throws -> Int {
            let q = b[i]
            let open = i
            i += 1
            var out: [UInt8] = []
            var blankStart = -1
            while true {
                guard i < n else { throw YError(kind: .unclosedString, offset: open, length: max(1, lineEnd(open) - open)) }
                let c = b[i]
                if c == q {
                    if q == 0x27, i + 1 < n, b[i + 1] == 0x27 {
                        out.append(0x27)
                        i += 2
                        blankStart = -1
                        continue
                    }
                    i += 1
                    break
                }
                if q == 0x22, c == 0x5C {
                    let e = at(i + 1)
                    if isBreak(e) {
                        i += 1
                        skipBreak()
                        skipBlanks()
                        blankStart = -1
                        continue
                    }
                    try appendEscape(into: &out)
                    blankStart = -1
                    continue
                }
                if isBreak(c) {
                    if blankStart >= 0 { out.removeSubrange(blankStart...) }
                    blankStart = -1
                    skipBreak()
                    var empties = 0
                    while true {
                        skipBlanks()
                        if i < n, isBreak(b[i]) { empties += 1; skipBreak(); continue }
                        break
                    }
                    if i >= n || isDocMarker(i) || startsBlockEntry(i) {
                        if i < n { i = lineStart(i) - 1 }
                        throw YError(kind: .unclosedString, offset: open, length: max(1, lineEnd(open) - open))
                    }
                    if empties == 0 { out.append(0x20) } else { out.append(contentsOf: repeatElement(0x0A, count: empties)) }
                    continue
                }
                if isBlank(c) {
                    if blankStart < 0 { blankStart = out.count }
                } else {
                    blankStart = -1
                }
                out.append(c)
                i += 1
            }
            return add(YNode(kind: .scalar, start: open, end: i, value: String(decoding: out, as: UTF8.self), style: q == 0x22 ? .doubleQuoted : .singleQuoted))
        }

        mutating func appendEscape(into out: inout [UInt8]) throws {
            let s = i
            let e = at(i + 1)
            i += 2
            func scalar(_ v: UInt32) { out.append(contentsOf: Array(String(Character(Unicode.Scalar(v) ?? "\u{FFFD}")).utf8)) }
            switch e {
            case 0x30: out.append(0x00)
            case 0x61: out.append(0x07)
            case 0x62: out.append(0x08)
            case 0x74, 0x09: out.append(0x09)
            case 0x6E: out.append(0x0A)
            case 0x76: out.append(0x0B)
            case 0x66: out.append(0x0C)
            case 0x72: out.append(0x0D)
            case 0x65: out.append(0x1B)
            case 0x20: out.append(0x20)
            case 0x22: out.append(0x22)
            case 0x2F: out.append(0x2F)
            case 0x5C: out.append(0x5C)
            case 0x4E: scalar(0x85)
            case 0x5F: scalar(0xA0)
            case 0x4C: scalar(0x2028)
            case 0x50: scalar(0x2029)
            case 0x78, 0x75, 0x55:
                let digits = e == 0x78 ? 2 : e == 0x75 ? 4 : 8
                var v: UInt32 = 0
                for k in 0..<digits {
                    let c = at(i + k)
                    let d: UInt32
                    switch c {
                    case 0x30...0x39: d = UInt32(c - 0x30)
                    case 0x41...0x46: d = UInt32(c - 0x41 + 10)
                    case 0x61...0x66: d = UInt32(c - 0x61 + 10)
                    default: throw YError(kind: .invalidEscape(b.string(s..<min(n, s + 2))), offset: s, length: 2)
                    }
                    v = v * 16 + d
                }
                i += digits
                scalar(v)
            default:
                throw YError(kind: .invalidEscape(b.string(s..<min(n, s + 2))), offset: s, length: 2)
            }
        }

        /// `|` literal or `>` folded block scalar. Content lines are indented more than `p`.
        mutating func parseBlockScalar(parent p: Int) throws -> Int {
            let s = i
            let literal = b[i] == 0x7C
            i += 1
            var chomp = 0
            var explicit = 0
            for _ in 0..<2 {
                guard i < n else { break }
                let c = b[i]
                if c == 0x2D, chomp == 0 { chomp = -1; i += 1 }
                else if c == 0x2B, chomp == 0 { chomp = 1; i += 1 }
                else if c >= 0x31, c <= 0x39, explicit == 0 { explicit = Int(c - 0x30); i += 1 }
            }
            let headerEnd = i
            let comment = takeLineComment()
            if i < n, !isBreak(b[i]) {
                throw YError(kind: .yamlBlockScalarHeader, offset: s, length: max(1, lineEnd(i) - s))
            }
            skipBreak()
            // Indentation: explicit, or that of the first non-empty line.
            var indent: Int
            if explicit > 0 {
                indent = max(0, p) + explicit
            } else {
                indent = -1
                var j = i
                while j < n {
                    let ls = j
                    while j < n, b[j] == 0x20 { j += 1 }
                    if j < n, isBreak(b[j]) {
                        if b[j] == 0x0D { j += 1 }
                        if j < n, b[j] == 0x0A { j += 1 }
                        continue
                    }
                    if j < n { indent = j - ls }
                    break
                }
                if indent <= p {
                    let id = add(YNode(kind: .scalar, start: s, end: headerEnd, value: "", style: literal ? .literal : .folded))
                    addLineComment(comment, to: id)
                    return id
                }
            }
            var content: [Range<Int>] = []
            var lastText = -1
            // The last content line ends with a line break (not the end of the file).
            var lastHasBreak = true
            var end = headerEnd
            while i < n {
                let ls = i
                var sp = 0
                while i < n, b[i] == 0x20 { i += 1; sp += 1 }
                let le = lineEnd(i)
                if i >= n || isBreak(b[i]) {
                    content.append(sp > indent ? (ls + indent)..<le : le..<le)
                    if sp > indent, literal { lastText = content.count - 1; end = le; lastHasBreak = le < n }
                    i = le
                    skipBreak()
                    continue
                }
                if sp < indent || (indent == 0 && isDocMarker(ls)) {
                    i = ls
                    break
                }
                content.append((ls + indent)..<le)
                lastText = content.count - 1
                end = le
                i = le
                lastHasBreak = i < n
                skipBreak()
            }
            var out = ""
            if lastText >= 0 {
                let body = content[0...lastText]
                if literal {
                    out = body.map { b.string($0) }.joined(separator: "\n")
                } else {
                    var prevMore: Bool?
                    var empties = 0
                    for r in body {
                        if r.isEmpty { empties += 1; continue }
                        let more = b[r.lowerBound] == 0x20 || b[r.lowerBound] == 0x09
                        if let pm = prevMore {
                            if !pm && !more {
                                out += empties == 0 ? " " : String(repeating: "\n", count: empties)
                            } else {
                                out += String(repeating: "\n", count: empties + 1)
                            }
                        } else {
                            out += String(repeating: "\n", count: empties)
                        }
                        out += b.string(r)
                        prevMore = more
                        empties = 0
                    }
                }
                let trailing = content.count - lastText - 1
                switch chomp {
                case -1: break
                case 1: out += String(repeating: "\n", count: trailing + (lastHasBreak ? 1 : 0))
                default: if lastHasBreak { out += "\n" }
                }
            } else if chomp == 1 {
                out = String(repeating: "\n", count: content.count)
            }
            // Leave `i` at the start of the line that ended the scalar.
            let id = add(YNode(kind: .scalar, start: s, end: end, value: out, style: literal ? .literal : .folded))
            addLineComment(comment, to: id)
            return id
        }

        // MARK: Aliases and properties

        mutating func readName() throws -> String {
            let s = i
            i += 1
            while i < n, !isWS(i), !isFlowIndicator(b[i]) { i += 1 }
            guard i > s + 1 else { throw YError(kind: .yamlUnexpectedContent, offset: s) }
            return b.string(s + 1..<i)
        }

        mutating func readTag(flow: Bool) -> String {
            let s = i
            if at(i + 1) == 0x3C { // !<verbatim>
                while i < n, b[i] != 0x3E, !isBreak(b[i]) { i += 1 }
                if i < n, b[i] == 0x3E { i += 1 }
                return b.string(s..<i)
            }
            while i < n, !isWS(i), !(flow && isFlowIndicator(b[i])) { i += 1 }
            return b.string(s..<i)
        }

        mutating func parseAlias() throws -> Int {
            let s = i
            let name = try readName()
            aliasCount += 1
            guard let target = anchors[name] else {
                errors.append(YError(kind: .yamlUnknownAlias(name), offset: s, length: i - s))
                return add(YNode(kind: .scalar, start: s, end: i, value: "*" + name, style: .plain))
            }
            return add(YNode(kind: .alias, start: s, end: i, alias: name, target: target))
        }

        // MARK: Flow collections

        mutating func skipFlowSpace(open: Int, close: UInt8) throws {
            var crossed = false
            while i < n {
                let c = b[i]
                if isBreak(c) { crossed = true; i += 1; continue }
                if c == 0x20 || c == 0x09 { i += 1; continue }
                if c == 0x23, i == 0 || isWS(i - 1) { _ = readComment(); continue }
                if isDocMarker(i) { break }
                if crossed, startsBlockEntry(i) {
                    i = lineStart(i) - 1
                    break
                }
                return
            }
            throw YError(kind: .unclosedBracket(close == 0x5D ? "[" : "{"), offset: open)
        }

        mutating func parseFlowCollection() throws -> Int {
            depth += 1
            defer { depth -= 1 }
            if depth > YAMLParser.maxDepth { throw YError(kind: .yamlTooDeep, offset: i) }
            let open = i
            let isMap = b[i] == 0x7B
            let close: UInt8 = isMap ? 0x7D : 0x5D
            i += 1
            let id = add(YNode(kind: isMap ? .mapping : .sequence, start: open, end: open))
            var kids: [Int] = []
            var starts: [Int] = []
            while true {
                try skipFlowSpace(open: open, close: close)
                if b[i] == close { i += 1; break }
                let memberStart = i
                if isMap {
                    if b[i] == 0x3F, isWS(i + 1) {
                        i += 1
                        try skipFlowSpace(open: open, close: close)
                    }
                    let key: Int
                    if b[i] == 0x3A, isWS(i + 1) || isFlowIndicator(at(i + 1)) {
                        key = nullNode(at: i)
                    } else {
                        key = try parseFlowNode(open: open, close: close)
                    }
                    try skipFlowSpace(open: open, close: close)
                    let value: Int
                    if b[i] == 0x3A {
                        i += 1
                        try skipFlowSpace(open: open, close: close)
                        value = b[i] == 0x2C || b[i] == close ? nullNode(at: i) : try parseFlowNode(open: open, close: close)
                    } else {
                        value = nullNode(at: i)
                    }
                    kids.append(key)
                    kids.append(value)
                    starts.append(memberStart)
                } else {
                    var item = try parseFlowNode(open: open, close: close)
                    try skipFlowSpace(open: open, close: close)
                    if b[i] == 0x3A, isWS(i + 1) || isFlowIndicator(at(i + 1)) || nodes[item].style == .doubleQuoted || nodes[item].style == .singleQuoted {
                        // `[key: value]`: a mapping with one pair.
                        i += 1
                        try skipFlowSpace(open: open, close: close)
                        let value = b[i] == 0x2C || b[i] == close ? nullNode(at: i) : try parseFlowNode(open: open, close: close)
                        var pair = YNode(kind: .mapping, start: nodes[item].start, end: nodes[value].end)
                        pair.children = [item, value]
                        pair.memberStarts = [nodes[item].start]
                        item = add(pair)
                    }
                    kids.append(item)
                }
                try skipFlowSpace(open: open, close: close)
                if b[i] == 0x2C { i += 1; continue }
                if b[i] == close { continue }
                throw YError(kind: .missingComma, offset: i)
            }
            nodes[id].end = i
            nodes[id].children = kids
            nodes[id].memberStarts = starts
            return id
        }

        mutating func parseFlowNode(open: Int, close: UInt8) throws -> Int {
            let start = i
            var anchor: String?
            var tag: String?
            while i < n {
                if b[i] == 0x26 { anchor = try readName(); try skipFlowSpace(open: open, close: close); continue }
                if b[i] == 0x21 { tag = readTag(flow: true); try skipFlowSpace(open: open, close: close); continue }
                break
            }
            let id: Int
            let c = b[i]
            switch c {
            case 0x5B, 0x7B: id = try parseFlowCollection()
            case 0x2A: id = try parseAlias()
            case 0x22, 0x27: id = try parseQuoted()
            case 0x2C, 0x5D, 0x7D:
                guard anchor != nil || tag != nil else { throw YError(kind: .missingValue, offset: i) }
                id = add(YNode(kind: .scalar, start: start, end: i, style: .plain))
            default:
                if c == 0x40 || c == 0x60 { throw YError(kind: .yamlReservedIndicator(String(UnicodeScalar(c))), offset: i) }
                id = parseFlowPlain()
            }
            if let tag { nodes[id].tag = tag }
            if let anchor {
                nodes[id].anchor = anchor
                anchors[anchor] = id
            }
            nodes[id].start = min(nodes[id].start, start)
            return id
        }

        mutating func parseFlowPlain() -> Int {
            let s = i
            var text: [UInt8] = []
            var end = s
            while true {
                let st = i
                while i < n {
                    let c = b[i]
                    if isBreak(c) || isFlowIndicator(c) { break }
                    if c == 0x3A, isWS(i + 1) || isFlowIndicator(at(i + 1)) { break }
                    if c == 0x23, i > st, isBlank(b[i - 1]) { break }
                    i += 1
                }
                var e = i
                while e > st, isBlank(b[e - 1]) { e -= 1 }
                if !text.isEmpty, e > st { text.append(0x20) }
                text.append(contentsOf: b[st..<e])
                if e > st { end = e }
                guard i < n, isBreak(b[i]) else { break }
                // Continue on the next line unless it starts with an indicator or a comment.
                var j = i
                while j < n, isBlank(b[j]) || isBreak(b[j]) { j += 1 }
                if j >= n || isFlowIndicator(b[j]) || b[j] == 0x23 || b[j] == 0x3A || isDocMarker(j) || startsBlockEntry(j) { break }
                i = j
            }
            return add(YNode(kind: .scalar, start: s, end: end, value: String(decoding: text, as: UTF8.self), style: .plain))
        }
    }

    // MARK: - Scalar resolution (YAML 1.2 core schema)

    /// Kind and JSON token for a scalar.
    static func resolve(_ v: String, style: YAMLScalarStyle, tag: String?) -> (JSONKind, String) {
        if let tag {
            let t = tag.hasPrefix("!<tag:yaml.org,2002:") ? "!!" + tag.dropFirst(20).dropLast() : tag
            switch t {
            case "!!str", "!": return (.string, JSONString.quote(v))
            case "!!null": return (.null, "null")
            case "!!bool":
                if let b = boolValue(v) { return (.bool, b ? "true" : "false") }
                return (.string, JSONString.quote(v))
            case "!!int", "!!float":
                if let num = number(v) { return (.number, num) }
                return (.string, JSONString.quote(v))
            default: break
            }
        }
        guard style == .plain || style == .none else { return (.string, JSONString.quote(v)) }
        switch v {
        case "", "~", "null", "Null", "NULL": return (.null, "null")
        default: break
        }
        if let b = boolValue(v) { return (.bool, b ? "true" : "false") }
        if let num = number(v) { return (.number, num) }
        return (.string, JSONString.quote(v))
    }

    static func boolValue(_ v: String) -> Bool? {
        switch v {
        case "true", "True", "TRUE": true
        case "false", "False", "FALSE": false
        default: nil
        }
    }

    /// A core-schema int or float as JSON number text, or nil. Text that JSON allows as is stays as written.
    static func number(_ v: String) -> String? {
        let u = Array(v.utf8)
        guard !u.isEmpty, u.count < 400 else { return nil }
        func digit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }
        // 0o17, 0x1F
        if u.count > 2, u[0] == 0x30, u[1] == 0x6F || u[1] == 0x78 {
            let radix = u[1] == 0x6F ? 8 : 16
            guard let n = UInt64(String(decoding: u[2...], as: UTF8.self), radix: radix) else { return nil }
            return String(n)
        }
        var k = 0
        var sign = ""
        if u[0] == 0x2D { sign = "-"; k = 1 } else if u[0] == 0x2B { k = 1 }
        let intStart = k
        while k < u.count, digit(u[k]) { k += 1 }
        var intPart = String(decoding: u[intStart..<k], as: UTF8.self)
        var frac: String?
        if k < u.count, u[k] == 0x2E {
            k += 1
            let fs = k
            while k < u.count, digit(u[k]) { k += 1 }
            frac = String(decoding: u[fs..<k], as: UTF8.self)
        }
        guard !intPart.isEmpty || !(frac ?? "").isEmpty else { return nil }
        var exp = ""
        if k < u.count, u[k] == 0x65 || u[k] == 0x45 {
            let es = k
            k += 1
            if k < u.count, u[k] == 0x2B || u[k] == 0x2D { k += 1 }
            let ds = k
            while k < u.count, digit(u[k]) { k += 1 }
            guard k > ds else { return nil }
            exp = String(decoding: u[es..<k], as: UTF8.self)
        }
        guard k == u.count else { return nil }
        while intPart.count > 1, intPart.hasPrefix("0") { intPart.removeFirst() }
        if intPart.isEmpty { intPart = "0" }
        var out = sign + intPart
        if let frac { out += "." + (frac.isEmpty ? "0" : frac) }
        return out + exp
    }

    // MARK: - Flattening into the JSON arena

    struct Flattener {
        let y: [YNode]
        let source: [UInt8]
        var out: [UInt8] = []
        var nodes: [JSONNodeRecord] = []
        var childIDs: [Int32] = []
        var info: [YAMLNodeInfo] = []
        var maxDepth = 0
        /// Alias copies stop growing the tree past this many nodes ("billion laughs").
        let budget: Int

        init(y: [YNode], source: [UInt8]) {
            self.y = y
            self.source = source
            budget = 2_000_000 + y.count
            out.reserveCapacity(source.count + source.count / 4)
            nodes.reserveCapacity(y.count)
            info.reserveCapacity(y.count)
        }

        mutating func run(_ docs: [Int]) {
            if docs.count > 1 {
                out.append(0x5B)
                nodes.append(JSONNodeRecord(kind: .array, parent: -1, index: 0, keyStart: -1, keyEnd: -1, valueStart: 0, valueEnd: 0, childStart: 0, childCount: 0, depth: 0))
                info.append(YAMLNodeInfo(start: 0, end: Int32(source.count), style: .none))
                var kids: [Int32] = []
                for (k, d) in docs.enumerated() {
                    if k > 0 { out.append(0x2C) }
                    kids.append(emit(d, parent: 0, index: Int32(k), key: nil, memberStart: -1, depth: 1))
                }
                out.append(0x5D)
                nodes[0].valueEnd = Int32(out.count)
                nodes[0].childStart = Int32(childIDs.count)
                nodes[0].childCount = Int32(kids.count)
                childIDs += kids
                maxDepth = max(maxDepth, 1)
            } else if let d = docs.first {
                _ = emit(d, parent: -1, index: 0, key: nil, memberStart: -1, depth: 0)
            } else {
                nodes.append(JSONNodeRecord(kind: .null, parent: -1, index: 0, keyStart: -1, keyEnd: -1, valueStart: 0, valueEnd: 4, childStart: 0, childCount: 0, depth: 0))
                out.append(contentsOf: Array("null".utf8))
                info.append(YAMLNodeInfo(start: 0, end: 0, style: .none))
            }
        }

        func keyText(_ k: Int) -> String {
            let node = y[k]
            switch node.kind {
            case .scalar: return node.value
            case .alias:
                let t = y[node.target]
                return t.kind == .scalar ? t.value : "*" + (node.alias ?? "")
            case .mapping, .sequence:
                return source.string(node.start..<node.end)
                    .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            }
        }

        mutating func emit(_ yid: Int, parent: Int32, index: Int32, key: String?, memberStart: Int, depth: Int32) -> Int32 {
            var t = yid
            var alias: String?
            if y[t].kind == .alias {
                alias = y[t].alias
                t = y[t].target
                var hops = 0
                while y[t].kind == .alias, hops < 64 { t = y[t].target; hops += 1 }
            }
            let id = Int32(nodes.count)
            var ks: Int32 = -1, ke: Int32 = -1
            if let key {
                ks = Int32(out.count)
                out.append(contentsOf: Array(JSONString.quote(key).utf8))
                ke = Int32(out.count)
                out.append(0x3A)
            }
            let vs = Int32(out.count)
            let src = y[yid]
            let target = y[t]
            nodes.append(JSONNodeRecord(kind: .null, parent: parent, index: index, keyStart: ks, keyEnd: ke, valueStart: vs, valueEnd: vs, childStart: 0, childCount: 0, depth: depth))
            info.append(YAMLNodeInfo(
                start: Int32(memberStart >= 0 ? min(memberStart, src.start) : src.start),
                end: Int32(src.end),
                anchor: alias == nil ? target.anchor : nil,
                alias: alias,
                tag: alias == nil ? target.tag : nil,
                comment: src.comment,
                lineComment: src.lineComment,
                style: target.kind == .scalar ? target.style : .none))
            if Int(depth) > maxDepth { maxDepth = Int(depth) }
            let tooBig = alias != nil && target.kind != .scalar && nodes.count >= budget
            switch target.kind {
            case .scalar, .alias:
                let (kind, token) = target.kind == .scalar ? YAMLParser.resolve(target.value, style: target.style, tag: target.tag) : (.string, JSONString.quote("*" + (alias ?? "")))
                nodes[Int(id)].kind = kind
                out.append(contentsOf: Array(token.utf8))
            case .mapping where !tooBig:
                nodes[Int(id)].kind = .object
                out.append(0x7B)
                var kids: [Int32] = []
                var p = 0
                while p + 1 < target.children.count {
                    if p > 0 { out.append(0x2C) }
                    kids.append(emit(target.children[p + 1], parent: id, index: Int32(kids.count), key: keyText(target.children[p]), memberStart: target.memberStarts[p / 2], depth: depth + 1))
                    p += 2
                }
                out.append(0x7D)
                nodes[Int(id)].childStart = Int32(childIDs.count)
                nodes[Int(id)].childCount = Int32(kids.count)
                childIDs += kids
            case .sequence where !tooBig:
                nodes[Int(id)].kind = .array
                out.append(0x5B)
                var kids: [Int32] = []
                for (k, c) in target.children.enumerated() {
                    if k > 0 { out.append(0x2C) }
                    kids.append(emit(c, parent: id, index: Int32(k), key: nil, memberStart: -1, depth: depth + 1))
                }
                out.append(0x5D)
                nodes[Int(id)].childStart = Int32(childIDs.count)
                nodes[Int(id)].childCount = Int32(kids.count)
                childIDs += kids
            default:
                nodes[Int(id)].kind = .string
                out.append(contentsOf: Array(JSONString.quote("*" + (alias ?? "")).utf8))
            }
            nodes[Int(id)].valueEnd = Int32(out.count)
            return id
        }
    }
}
