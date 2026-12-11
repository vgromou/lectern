import Testing
import Foundation
@testable import LecternKit

@Suite struct JSONRepairTests {

    @Test func repairsBrokenSample() throws {
        let r = try #require(JSONRepair.repair(Fixtures.sample("broken.json")))
        #expect(r.changes.count == 2)
        #expect(r.changes[0] == .init(line: 3, kind: .addedComma(after: "\"0.3.0\"")))
        #expect(r.changes[1] == .init(line: 6, kind: .removedComma(before: "}")))
        #expect(JSONParser.parse(r.text, choice: .json).isParsed)
        #expect(r.text.contains("\"version\": \"0.3.0\",\n"))
        #expect(r.text.contains("\"main\": \"index.js\"\n}"))
    }

    @Test func closesBracketsAtEnd() throws {
        let r = try #require(JSONRepair.repair("{\n  \"a\": [1, 2,\n"))
        #expect(r.text == "{\n  \"a\": [1, 2\n  ]\n}\n")
        #expect(r.changes.map(\.kind) == [.removedTrailingComma, .addedClosingBracket("]"), .addedClosingBracket("}")])
        #expect(r.changes.map(\.line) == [2, 3, 4])
    }

    @Test func refusesAmbiguousFiles() {
        #expect(JSONRepair.repair("{\"a\": 'x'}") == nil)
        #expect(JSONRepair.repair("{\"a\": 1} // c") == nil)
        #expect(JSONRepair.repair("[1, 2}") == nil)
        #expect(JSONRepair.repair("{\"a\": 1}") == nil)
        #expect(JSONRepair.repair("{\"a\" 1}") == nil)
    }

    @Test func shortensLongTokensInChangeText() throws {
        let r = try #require(JSONRepair.repair("[\"abcdefghijklmnopqrstuvwxyz\" 1]"))
        #expect(r.changes.first?.kind == .addedComma(after: "\"abcdefghijklmnop…"))
    }
}

@Suite struct JSONScannerTests {
    static let quickLookBroken = """
    {
      "name": "lectern-json",
      "version": "0.3.0"
      "private": true,
      "keywords": ["json", "viewer",],
      "license": 'MIT',
      "main": "index.js",
    }
    """

    @Test func collectsEveryError() {
        let issues = JSONErrorScanner.scan(Self.quickLookBroken)
        #expect(issues.map(\.kind) == [.missingComma, .extraComma, .needsDoubleQuotes, .extraComma])
        #expect(issues.map(\.line) == [3, 5, 6, 7])
        #expect(issues[2].length == 5)
    }

    @Test func tolerantModeAllowsCommentsAndTrailingCommas() {
        #expect(JSONErrorScanner.scan("{\n // c\n \"a\": [1,],\n}", tolerant: true).isEmpty)
        #expect(JSONErrorScanner.scan("{\n // c\n \"a\": [1,],\n}").map(\.kind) == [.commentsNotAllowed, .extraComma, .extraComma])
    }

    @Test func unclosedBracketsAndStrings() {
        #expect(JSONErrorScanner.scan("{\"a\": [1").map(\.kind) == [.unclosedBracket("{"), .unclosedBracket("[")])
        #expect(JSONErrorScanner.scan("[\"abc]").map(\.kind) == [.unclosedString, .unclosedBracket("[")])
        #expect(JSONErrorScanner.scan("{\"a\": }").map(\.kind) == [.missingValue])
        #expect(JSONErrorScanner.scan("[1]]").map(\.kind) == [.extraBracket])
        #expect(JSONErrorScanner.scan("[1} ").map(\.kind) == [.expectedBracket("]")])
        #expect(JSONErrorScanner.scan("{\"a\" \"b\"}").map(\.kind) == [.missingColon])
        #expect(JSONErrorScanner.scan("{\"a\":: 1}").map(\.kind) == [.extraColon])
        #expect(JSONErrorScanner.scan("{1: 2}").map(\.kind).first == .expectedKey)
        #expect(JSONErrorScanner.scan("[1] [2]").map(\.kind) == [.contentAfterEnd])
    }
}

@Suite struct JSONFormatterTests {

    @Test func prettyAndMinified() {
        let doc = JSONParser.parse(#"{"a":[1,2.50,{"b":"x\/y"}],"e":{},"f":[]}"#)
        #expect(JSONFormatter.format(doc, node: 0) == """
        {
          "a": [
            1,
            2.50,
            {
              "b": "x/y"
            }
          ],
          "e": {},
          "f": []
        }
        """)
        #expect(JSONFormatter.format(doc, node: 0, minified: true) == #"{"a":[1,2.50,{"b":"x/y"}],"e":{},"f":[]}"#)
        #expect(JSONFormatter.oneLineSize(doc, 0) == 40)
    }

    @Test func sortedKeysAreDisplayOnly() {
        let doc = JSONParser.parse(#"{"b":1,"a":2,"C":3}"#)
        #expect(JSONFormatter.format(doc, node: 0, minified: true, sortedKeys: true) == #"{"a":2,"b":1,"C":3}"#)
        #expect(doc.children(0).map { doc.keyText($0) } == ["b", "a", "C"])
    }

    @Test func previews() {
        let doc = JSONParser.parse(#"{"id":"ord_1042","customer":"Anna Smirnova & Co., London","total":5980,"items":[1,2],"meta":{}}"#)
        #expect(JSONFormatter.preview(doc, 0) == #"id: "ord_1042", customer: "Anna Smirnova &…", …"#)
        let arr = JSONParser.parse("[1,[2],{}]")
        #expect(JSONFormatter.preview(arr, 0) == "1, […], {}")
    }

    @Test func jsonLinesDocument() {
        let doc = JSONParser.parse("{\"a\":1}\n{\"b\":2}\n", choice: .jsonLines)
        #expect(JSONFormatter.formatDocument(doc, minified: true) == "{\"a\":1}\n{\"b\":2}")
        #expect(JSONFormatter.formatDocument(doc).hasPrefix("[\n  {\n    \"a\": 1"))
    }
}

@Suite struct JSONPathTests {
    let path: [PathSegment] = [.key("orders"), .index(0), .key("ship.to"), .key("it's"), .key("a/b~c")]

    @Test func formats() {
        #expect(JSONPathFormat.jsonPath.format(path) == #"$.orders[0]['ship.to']['it\'s']['a/b~c']"#)
        #expect(JSONPathFormat.javaScript.format(path) == #"data.orders[0]["ship.to"]["it's"]["a/b~c"]"#)
        #expect(JSONPathFormat.jq.format(path) == #".orders[0]."ship.to"."it's"."a/b~c""#)
        #expect(JSONPathFormat.pointer.format(path) == "/orders/0/ship.to/it's/a~1b~0c")
        #expect(JSONPathFormat.jq.format([.index(2), .key("a")]) == ".[2].a")
        #expect(JSONPathFormat.jq.format([]) == ".")
        #expect(JSONPathFormat.jsonPath.format([]) == "$")
        #expect(JSONPathFormat.javaScript.format([]) == "data")
        #expect(JSONPathFormat.pointer.format([]) == "")
        #expect(JSONPathFormat.jsonPath.pieces([.key("a"), .index(1)]) == ["$", ".a", "[1]"])
    }

    @Test func parsesQueries() {
        #expect(JSONPathQuery.parse("$.data[0].id") == JSONPathQuery(segments: [.key("data"), .index(0), .key("id")], isIncomplete: false))
        #expect(JSONPathQuery.parse(#"$['a.b']["c\"d"]"#).segments == [.key("a.b"), .key("c\"d")])
        #expect(JSONPathQuery.parse("$.orders[").isIncomplete)
        #expect(JSONPathQuery.parse("$.").isIncomplete)
        #expect(JSONPathQuery.parse("$").segments.isEmpty)
    }

    @Test func resolvesQueries() {
        let doc = JSONParser.parse(Fixtures.sample("orders.json"))
        let id = JSONPathQuery.parse("$.data[0].id").resolve(in: doc)
        #expect(id != nil)
        #expect(doc.stringValue(id!).hasPrefix("ord_"))
        #expect(JSONPathQuery.parse("$.data[999]").resolve(in: doc) == nil)
        #expect(JSONPathQuery.parse("$.nope").resolve(in: doc) == nil)
        #expect(JSONPathQuery.parse("$").resolve(in: doc) == nil)
        #expect(JSONPathFormat.jsonPath.format(doc.path(id!)) == "$.data[0].id")
    }
}

@Suite struct JSONLexerTests {
    @Test func classifiesTokens() {
        let toks = JSONLexer.tokens("{\"k\": \"v\", \"n\": -1.5e3, \"t\": true // c\n}")
        let kinds = toks.map(\.kind)
        #expect(kinds == [.punctuation, .key, .punctuation, .string, .punctuation, .key, .punctuation, .number, .punctuation, .key, .punctuation, .literal, .comment, .punctuation])
        #expect(toks[1].range == NSRange(location: 1, length: 3))
    }

    @Test func utf16Ranges() {
        let toks = JSONLexer.tokens("[\"😀\", 1]")
        #expect(toks[1].range == NSRange(location: 1, length: 4))
        #expect(toks[3].range == NSRange(location: 7, length: 1))
    }

    @Test func detectsComments() {
        #expect(JSONLexer.containsComments(Array("{\"url\": \"http://x\"}".utf8)) == false)
        #expect(JSONLexer.containsComments(Array("{} // x".utf8)))
        #expect(JSONLexer.containsComments(Array("/* x */ {}".utf8)))
    }
}
