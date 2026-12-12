import Foundation

/// Fast single-pass parser for JSON, JSONC and JSON Lines. On failure the error scanner collects every error.
public enum JSONParser {

    /// Parses with the given format choice. `fileName` helps auto-detection (`.jsonl`, `.ndjson`, `.jsonc`).
    public static func parse(_ text: String, choice: JSONFormatChoice = .auto, fileName: String? = nil) -> JSONDocument {
        parse(bytes: Array(text.utf8), choice: choice, fileName: fileName)
    }

    public static func parse(bytes: [UInt8], choice: JSONFormatChoice = .auto, fileName: String? = nil) -> JSONDocument {
        let start = DispatchTime.now().uptimeNanoseconds
        let doc: JSONDocument
        if let mode = choice.fixedMode {
            doc = parse(bytes: bytes, mode: mode)
        } else {
            doc = parseAuto(bytes: bytes, fileName: fileName)
        }
        doc.parseDuration = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        return doc
    }

    /// The mode Auto would pick.
    public static func detectMode(bytes: [UInt8], fileName: String?) -> JSONMode {
        parseAuto(bytes: bytes, fileName: fileName).mode
    }

    static func parseAuto(bytes: [UInt8], fileName: String?) -> JSONDocument {
        let ext = fileName.map { ($0 as NSString).pathExtension.lowercased() } ?? ""
        if ext == "jsonl" || ext == "ndjson" { return parse(bytes: bytes, mode: .jsonLines) }
        // YAML reads almost any text, so it is chosen only by extension (or by hand), never as a fallback.
        if ext == "yml" || ext == "yaml" { return parse(bytes: bytes, mode: .yaml) }
        let strict = parse(bytes: bytes, mode: .json)
        if strict.isParsed { return strict }
        let tolerant = parse(bytes: bytes, mode: .jsonc)
        if tolerant.isParsed { return tolerant }
        return ext == "jsonc" ? tolerant : strict
    }

    public static func parse(bytes: [UInt8], mode: JSONMode) -> JSONDocument {
        if mode == .yaml { return YAMLParser.parse(bytes: bytes) }
        let lines = LineIndex(bytes: bytes)
        let hasComments = JSONLexer.containsComments(bytes)
        switch mode {
        case .json, .jsonc:
            var core = Core(bytes: bytes, tolerant: mode == .jsonc)
            if let failure = core.parseDocument(range: 0..<bytes.count) {
                let issues = collectIssues(bytes: bytes, lines: lines, range: 0..<bytes.count, tolerant: mode == .jsonc, failure: failure)
                return JSONDocument(bytes: bytes, mode: mode, nodes: [], childIDs: [], issues: issues, lineIndex: lines, maxDepth: 0, hasComments: hasComments)
            }
            return JSONDocument(bytes: bytes, mode: mode, nodes: core.nodes, childIDs: core.childIDs, issues: [], lineIndex: lines, maxDepth: core.maxDepth, hasComments: hasComments)
        case .jsonLines:
            return parseLines(bytes: bytes, lines: lines, hasComments: hasComments)
        case .yaml:
            return YAMLParser.parse(bytes: bytes)
        }
    }

    static func parseLines(bytes: [UInt8], lines: LineIndex, hasComments: Bool) -> JSONDocument {
        var core = Core(bytes: bytes, tolerant: false)
        core.depthOffset = 1
        // Synthetic root array.
        core.nodes.append(JSONNodeRecord(kind: .array, parent: -1, index: 0, keyStart: -1, keyEnd: -1, valueStart: 0, valueEnd: Int32(bytes.count), childStart: 0, childCount: 0, depth: 0))
        var rootKids: [Int32] = []
        var issues: [ParseIssue] = []
        for l in 1...lines.lineCount {
            let r = lines.byteRange(ofLine: l)
            if bytes[r].allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) { continue }
            let first = Int32(core.nodes.count)
            core.nextParent = 0
            core.nextIndex = Int32(rootKids.count)
            if let failure = core.parseDocument(range: r) {
                issues += collectIssues(bytes: bytes, lines: lines, range: r, tolerant: false, failure: failure)
                core.nodes.removeSubrange(Int(first)...)
                continue
            }
            rootKids.append(first)
        }
        if !issues.isEmpty {
            return JSONDocument(bytes: bytes, mode: .jsonLines, nodes: [], childIDs: [], issues: issues, lineIndex: lines, maxDepth: 0, hasComments: hasComments)
        }
        core.nodes[0].childStart = Int32(core.childIDs.count)
        core.nodes[0].childCount = Int32(rootKids.count)
        core.childIDs += rootKids
        return JSONDocument(bytes: bytes, mode: .jsonLines, nodes: core.nodes, childIDs: core.childIDs, issues: [], lineIndex: lines, maxDepth: max(rootKids.isEmpty ? 0 : 1, core.maxDepth), hasComments: hasComments)
    }

    /// Merges the scanner's list with the parser's own error (which can catch things the scanner can't).
    static func collectIssues(bytes: [UInt8], lines: LineIndex, range: Range<Int>, tolerant: Bool, failure: Failure) -> [ParseIssue] {
        var scanned = JSONErrorScanner.scan(bytes: bytes, lines: lines, range: range, tolerant: tolerant)
        let scannerBlind: Bool
        switch failure.kind {
        case .lineBreakInString, .invalidEscape, .unclosedComment, .emptyDocument: scannerBlind = true
        default: scannerBlind = false
        }
        if scanned.isEmpty || scannerBlind {
            var b = IssueBuilder(bytes: bytes, lines: lines)
            b.add(failure.kind, at: failure.offset, byteLength: failure.length)
            let issue = b.issues[0]
            if !scanned.contains(where: { $0.line == issue.line && $0.kind == issue.kind }) {
                scanned.append(issue)
            }
        }
        scanned.sort { ($0.byteRange.lowerBound, $0.kind.code) < ($1.byteRange.lowerBound, $1.kind.code) }
        return scanned
    }

    struct Failure: Error {
        var kind: IssueKind
        var offset: Int
        var length: Int = 1
    }

    // MARK: - Core

    struct Core {
        let bytes: [UInt8]
        let tolerant: Bool
        var nodes: [JSONNodeRecord] = []
        var childIDs: [Int32] = []
        var maxDepth = 0
        var depthOffset: Int32 = 0
        var nextParent: Int32 = -1
        var nextIndex: Int32 = 0
        var i = 0
        var end = 0

        init(bytes: [UInt8], tolerant: Bool) {
            self.bytes = bytes
            self.tolerant = tolerant
            nodes.reserveCapacity(max(16, bytes.count / 12))
            childIDs.reserveCapacity(max(16, bytes.count / 12))
        }

        private struct Frame {
            var id: Int32
            var isObject: Bool
            var kidsStart: Int
            var count: Int32
        }

        /// Returns nil on success.
        mutating func parseDocument(range: Range<Int>) -> Failure? {
            i = range.lowerBound
            end = range.upperBound
            if i == 0, end >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { i = 3 }
            do {
                try skipWS()
                if i >= end { throw Failure(kind: .emptyDocument, offset: max(range.lowerBound, min(i, end - 1))) }
                try parseValue()
                try skipWS()
                if i < end { throw Failure(kind: .contentAfterEnd, offset: i) }
                return nil
            } catch let f as Failure {
                return f
            } catch {
                return Failure(kind: .unknownValue, offset: i)
            }
        }

        @inline(__always) mutating func skipWS() throws {
            while i < end {
                let c = bytes[i]
                if c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D { i += 1; continue }
                if c == 0xEF, i + 2 < end, bytes[i + 1] == 0xBB, bytes[i + 2] == 0xBF { i += 3; continue }
                if c == 0x2F, i + 1 < end, bytes[i + 1] == 0x2F || bytes[i + 1] == 0x2A {
                    if !tolerant { throw Failure(kind: .commentsNotAllowed, offset: i, length: 2) }
                    if bytes[i + 1] == 0x2F {
                        while i < end, bytes[i] != 0x0A { i += 1 }
                    } else {
                        let open = i
                        i += 2
                        while i + 1 < end, !(bytes[i] == 0x2A && bytes[i + 1] == 0x2F) { i += 1 }
                        if i + 1 >= end { throw Failure(kind: .unclosedComment, offset: open, length: 2) }
                        i += 2
                    }
                    continue
                }
                return
            }
        }

        private mutating func addNode(_ kind: JSONKind, parent: Int32, index: Int32, keyStart: Int, keyEnd: Int, valueStart: Int, depth: Int32) -> Int32 {
            let id = Int32(nodes.count)
            nodes.append(JSONNodeRecord(kind: kind, parent: parent, index: index, keyStart: Int32(keyStart), keyEnd: Int32(keyEnd), valueStart: Int32(valueStart), valueEnd: Int32(valueStart), childStart: 0, childCount: 0, depth: depth))
            if Int(depth) > maxDepth { maxDepth = Int(depth) }
            return id
        }

        /// Iterative value parser (no recursion, so deep files don't overflow the stack).
        mutating func parseValue() throws {
            var stack: [Frame] = []
            var pending: [Int32] = []
            var keyStart = -1, keyEnd = -1

            while true {
                // Parse one value at i.
                try skipWS()
                guard i < end else {
                    if let top = stack.last { throw Failure(kind: .unclosedBracket(top.isObject ? "{" : "["), offset: Int(nodes[Int(top.id)].valueStart)) }
                    throw Failure(kind: .missingValue, offset: max(0, end - 1))
                }
                let pid: Int32, pidx: Int32, depth: Int32
                if let top = stack.last {
                    pid = top.id; pidx = top.count; depth = nodes[Int(top.id)].depth + 1
                } else {
                    pid = nextParent; pidx = nextIndex; depth = depthOffset
                }
                let c = bytes[i]
                switch c {
                case 0x7B, 0x5B: // { [
                    let isObject = c == 0x7B
                    let id = addNode(isObject ? .object : .array, parent: pid, index: pidx, keyStart: keyStart, keyEnd: keyEnd, valueStart: i, depth: depth)
                    if !stack.isEmpty { pending.append(id); stack[stack.count - 1].count += 1 }
                    i += 1
                    stack.append(Frame(id: id, isObject: isObject, kidsStart: pending.count, count: 0))
                    try skipWS()
                    let close: UInt8 = isObject ? 0x7D : 0x5D
                    if i < end, bytes[i] == close {
                        i += 1
                        closeFrame(&stack, &pending)
                    } else if isObject {
                        try readKey(&keyStart, &keyEnd)
                        continue
                    } else {
                        keyStart = -1; keyEnd = -1
                        continue
                    }
                case 0x22: // "
                    let s = i
                    try scanString()
                    let id = addNode(.string, parent: pid, index: pidx, keyStart: keyStart, keyEnd: keyEnd, valueStart: s, depth: depth)
                    nodes[Int(id)].valueEnd = Int32(i)
                    if !stack.isEmpty { pending.append(id); stack[stack.count - 1].count += 1 }
                default:
                    let s = i
                    let kind: JSONKind
                    if c == 0x2D || (c >= 0x30 && c <= 0x39) {
                        guard scanNumber() else { throw Failure(kind: .unknownValue, offset: s, length: tokenLength(s)) }
                        kind = .number
                    } else if matchWord("true") || matchWord("false") {
                        kind = .bool
                    } else if matchWord("null") {
                        kind = .null
                    } else {
                        if stack.last?.isObject == false, c == 0x5D, tolerant == false { throw Failure(kind: .extraComma, offset: s) }
                        throw Failure(kind: .unknownValue, offset: s, length: tokenLength(s))
                    }
                    let id = addNode(kind, parent: pid, index: pidx, keyStart: keyStart, keyEnd: keyEnd, valueStart: s, depth: depth)
                    nodes[Int(id)].valueEnd = Int32(i)
                    if !stack.isEmpty { pending.append(id); stack[stack.count - 1].count += 1 }
                }
                // After a value: commas and closing brackets.
                while true {
                    guard let top = stack.last else { return }
                    try skipWS()
                    let close: UInt8 = top.isObject ? 0x7D : 0x5D
                    guard i < end else {
                        throw Failure(kind: .unclosedBracket(top.isObject ? "{" : "["), offset: Int(nodes[Int(top.id)].valueStart))
                    }
                    let d = bytes[i]
                    if d == 0x2C {
                        let comma = i
                        i += 1
                        try skipWS()
                        if i < end, bytes[i] == close {
                            if !tolerant { throw Failure(kind: .extraComma, offset: comma) }
                            i += 1
                            closeFrame(&stack, &pending)
                            continue
                        }
                        if top.isObject { try readKey(&keyStart, &keyEnd) } else { keyStart = -1; keyEnd = -1 }
                        break
                    }
                    if d == close {
                        i += 1
                        closeFrame(&stack, &pending)
                        continue
                    }
                    if top.isObject, d == 0x22 { throw Failure(kind: .missingComma, offset: i) }
                    if d == 0x22 || d == 0x7B || d == 0x5B || d == 0x2D || (d >= 0x30 && d <= 0x39) || d == 0x74 || d == 0x66 || d == 0x6E {
                        throw Failure(kind: .missingComma, offset: i)
                    }
                    if d == 0x7D || d == 0x5D { throw Failure(kind: .expectedBracket(top.isObject ? "}" : "]"), offset: i) }
                    throw Failure(kind: .expectedBracket(top.isObject ? "}" : "]"), offset: i, length: tokenLength(i))
                }
            }
        }

        private mutating func closeFrame(_ stack: inout [Frame], _ pending: inout [Int32]) {
            let f = stack.removeLast()
            let id = Int(f.id)
            nodes[id].valueEnd = Int32(i)
            nodes[id].childStart = Int32(childIDs.count)
            nodes[id].childCount = f.count
            childIDs.append(contentsOf: pending[f.kidsStart...])
            pending.removeSubrange(f.kidsStart...)
        }

        private mutating func readKey(_ ks: inout Int, _ ke: inout Int) throws {
            try skipWS()
            guard i < end else { throw Failure(kind: .expectedKey, offset: max(0, end - 1)) }
            if bytes[i] == 0x27 { throw Failure(kind: .needsDoubleQuotes, offset: i, length: tokenLength(i)) }
            guard bytes[i] == 0x22 else {
                if bytes[i] == 0x7D, !tolerant { throw Failure(kind: .extraComma, offset: i) }
                throw Failure(kind: isIdentStart(bytes[i]) ? .unquotedKey : .expectedKey, offset: i, length: tokenLength(i))
            }
            ks = i
            try scanString()
            ke = i
            try skipWS()
            guard i < end, bytes[i] == 0x3A else { throw Failure(kind: .missingColon, offset: min(i, max(0, end - 1))) }
            i += 1
        }

        private func isIdentStart(_ c: UInt8) -> Bool {
            (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
        }

        private func tokenLength(_ s: Int) -> Int {
            var j = s
            while j < end {
                let c = bytes[j]
                if c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D || c == 0x2C || c == 0x3A || c == 0x7D || c == 0x5D || c == 0x7B || c == 0x5B { break }
                j += 1
            }
            return max(1, j - s)
        }

        @inline(__always) private mutating func scanString() throws {
            let open = i
            i += 1
            while i < end {
                let c = bytes[i]
                if c == 0x22 { i += 1; return }
                if c == 0x5C {
                    guard i + 1 < end else { break }
                    let e = bytes[i + 1]
                    switch e {
                    case 0x22, 0x5C, 0x2F, 0x62, 0x66, 0x6E, 0x72, 0x74: i += 2
                    case 0x75:
                        guard i + 6 <= end, JSONString.hex4(bytes, i + 2) != nil else {
                            throw Failure(kind: .invalidEscape("\\u"), offset: i, length: 2)
                        }
                        i += 6
                    default:
                        throw Failure(kind: .invalidEscape("\\" + bytes.string(i + 1..<min(end, i + 2))), offset: i, length: 2)
                    }
                    continue
                }
                if c == 0x0A || c == 0x0D { throw Failure(kind: .lineBreakInString, offset: i) }
                i += 1
            }
            throw Failure(kind: .unclosedString, offset: open, length: i - open)
        }

        @inline(__always) private mutating func scanNumber() -> Bool {
            if bytes[i] == 0x2D { i += 1 }
            guard i < end else { return false }
            if bytes[i] == 0x30 {
                i += 1
            } else if bytes[i] >= 0x31 && bytes[i] <= 0x39 {
                while i < end, bytes[i] >= 0x30 && bytes[i] <= 0x39 { i += 1 }
            } else { return false }
            if i + 1 < end, bytes[i] == 0x2E, bytes[i + 1] >= 0x30 && bytes[i + 1] <= 0x39 {
                i += 1
                while i < end, bytes[i] >= 0x30 && bytes[i] <= 0x39 { i += 1 }
            }
            if i < end, bytes[i] == 0x65 || bytes[i] == 0x45 {
                var j = i + 1
                if j < end, bytes[j] == 0x2B || bytes[j] == 0x2D { j += 1 }
                if j < end, bytes[j] >= 0x30 && bytes[j] <= 0x39 {
                    while j < end, bytes[j] >= 0x30 && bytes[j] <= 0x39 { j += 1 }
                    i = j
                }
            }
            return true
        }

        @inline(__always) private mutating func matchWord(_ w: StaticString) -> Bool {
            let n = w.utf8CodeUnitCount
            guard i + n <= end else { return false }
            let p = w.utf8Start
            for k in 0..<n where bytes[i + k] != p[k] { return false }
            i += n
            return true
        }
    }
}
