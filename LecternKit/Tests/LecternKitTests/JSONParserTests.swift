import Testing
@testable import LecternKit

@Suite struct JSONParserTests {

    @Test func parsesScalarsAndKeepsRawNumbers() {
        let doc = JSONParser.parse(#"{"a": 1.50, "big": 12345678901234567890, "s": "x\ny", "t": true, "n": null}"#)
        #expect(doc.isParsed)
        #expect(doc.mode == .json)
        let root = doc.root!
        #expect(doc.kind(root) == .object)
        #expect(doc.childCount(root) == 5)
        let a = doc.child(root, at: 0)
        #expect(doc.rawValue(a) == "1.50")
        #expect(doc.keyText(a) == "a")
        let big = doc.child(root, at: 1)
        #expect(doc.rawValue(big) == "12345678901234567890")
        #expect(doc.isUnsafeInteger(big))
        #expect(!doc.isUnsafeInteger(a))
        let s = doc.child(root, at: 2)
        #expect(doc.stringValue(s) == "x\ny")
        #expect(doc.displayValue(s) == "x\\ny")
        #expect(doc.kind(doc.child(root, at: 3)) == .bool)
        #expect(doc.kind(doc.child(root, at: 4)) == .null)
    }

    @Test func keepsKeyOrderAndDuplicates() {
        let doc = JSONParser.parse(#"{"z":1,"a":2,"z":3}"#)
        #expect(doc.children(doc.root!).map { doc.keyText($0) } == ["z", "a", "z"])
    }

    @Test func preOrderIdsAndStructure() {
        let doc = JSONParser.parse(#"{"a":[1,{"b":2}],"c":{}}"#)
        #expect(doc.nodeCount == 6)
        #expect(doc.maxDepth == 3)
        let a = doc.child(0, at: 0)
        #expect(a == 1)
        #expect(doc.children(a) == [2, 3])
        #expect(doc.path(4) == [.key("a"), .index(1), .key("b")])
        #expect(doc.subtreeSize(a) == 4)
        #expect(doc.subtreeSize(0) == 6)
        #expect(doc.isAncestor(1, of: 4))
        #expect(!doc.isAncestor(5, of: 4))
        #expect(doc.parent(4) == 3)
        #expect(doc.depth(4) == 3)
    }

    @Test func linesOfNodes() {
        let doc = JSONParser.parse("{\n  \"a\": 1,\n  \"b\": [\n    2\n  ]\n}")
        #expect(doc.line(doc.child(0, at: 0)) == 2)
        let b = doc.child(0, at: 1)
        #expect(doc.line(b) == 3)
        #expect(doc.line(doc.child(b, at: 0)) == 4)
    }

    @Test func unicodeEscapesAndSurrogates() {
        let doc = JSONParser.parse(#"["é", "😀", "\/"]"#)
        #expect(doc.isParsed)
        #expect(doc.stringValue(1) == "é")
        #expect(doc.stringValue(2) == "😀")
        #expect(doc.stringValue(3) == "/")
    }

    @Test func autoDetectsJSONC() {
        let doc = JSONParser.parse(Fixtures.sample("settings.jsonc"), fileName: "settings.jsonc")
        #expect(doc.isParsed)
        #expect(doc.mode == .jsonc)
        #expect(doc.hasComments)
        let strict = JSONParser.parse(Fixtures.sample("settings.jsonc"), choice: .json)
        #expect(!strict.isParsed)
        #expect(strict.issues.contains { $0.kind == .commentsNotAllowed })
        #expect(strict.issues.contains { $0.kind == .extraComma })
    }

    @Test func autoDetectsJSONLinesByExtension() {
        let doc = JSONParser.parse(Fixtures.sample("events.jsonl"), fileName: "events.jsonl")
        #expect(doc.mode == .jsonLines)
        #expect(doc.isParsed)
        #expect(doc.childCount(0) > 3)
        #expect(doc.kind(doc.child(0, at: 0)) == .object)
        #expect(doc.depth(doc.child(0, at: 0)) == 1)
        #expect(doc.line(doc.child(0, at: 1)) == 2)
    }

    @Test func jsonLinesReportsEachBrokenLine() {
        let doc = JSONParser.parse("{\"a\":1}\n{\"b\":}\n\n[1 2]\n", choice: .jsonLines)
        #expect(!doc.isParsed)
        #expect(doc.issues.map(\.line) == [2, 4])
        #expect(doc.issues.map(\.kind) == [.missingValue, .missingComma])
    }

    @Test func samplesParse() {
        for name in ["orders.json", "package.json"] {
            let doc = JSONParser.parse(Fixtures.sample(name), fileName: name)
            #expect(doc.isParsed, "\(name)")
            #expect(doc.mode == .json)
            #expect(!doc.hasComments)
        }
    }

    @Test func strictErrorsForCommonMistakes() {
        func kinds(_ s: String) -> [IssueKind] { JSONParser.parse(s, choice: .json).issues.map(\.kind) }
        #expect(kinds("{'a': 1}") == [.needsDoubleQuotes])
        #expect(kinds("{a: 1}") == [.unquotedKey])
        #expect(kinds("[1, 2,]") == [.extraComma])
        #expect(kinds("[1] 2") == [.contentAfterEnd])
        #expect(kinds("") == [.emptyDocument])
        #expect(kinds("{\"a\" 1}") == [.missingColon])
        #expect(kinds("[\"a\nb\"]").contains(.lineBreakInString) || kinds("[\"a\nb\"]").contains(.unclosedString))
        #expect(kinds(#"["\q"]"#) == [.invalidEscape("\\q")])
        #expect(kinds("[1, 2") == [.unclosedBracket("[")])
        #expect(kinds("{\"a\": 1}}") == [.extraBracket])
        #expect(kinds("[tru]") == [.unknownValue])
    }

    @Test func brokenJSONGolden() {
        let doc = JSONParser.parse(Fixtures.sample("broken.json"), fileName: "broken.json")
        #expect(!doc.isParsed)
        let lines = doc.issues.map { "\($0.line):\($0.column) \($0.kind.code) \($0.englishMessage)" }.joined(separator: "\n")
        #expect(lines == Fixtures.golden("broken.json.errors.txt").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test func columnsCountUTF16() {
        let doc = JSONParser.parse("{\"ключ😀\": 1 2}", choice: .json)
        #expect(doc.issues.first?.kind == .missingComma)
        // The comma is missing after "1": column 12 counting 😀 as two UTF-16 units.
        #expect(doc.issues.first?.column == 12)
    }

    @Test func deepNestingDoesNotOverflow() {
        let depth = 20000
        let s = String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
        let doc = JSONParser.parse(s)
        #expect(doc.isParsed)
        #expect(doc.maxDepth == depth - 1)
    }
}
