import Testing
@testable import LecternKit

@Suite struct YAMLTests {

    /// The document as one line of JSON.
    func json(_ yaml: String) -> String {
        let doc = YAMLParser.parse(yaml)
        #expect(doc.issues.isEmpty, "\(doc.issues.map { "\($0.line):\($0.column) \($0.englishMessage)" })")
        return JSONFormatter.formatDocument(doc, minified: true)
    }

    func errors(_ yaml: String) -> [String] {
        YAMLParser.parse(yaml).issues.map { "\($0.line):\($0.kind.code)" }
    }

    @Test func blockMappingsAndSequences() {
        #expect(json("a: 1\nb: two\nc:\n  - x\n  - y: 2\n    z: 3\n") == #"{"a":1,"b":"two","c":["x",{"y":2,"z":3}]}"#)
        #expect(json("key:\n- a\n- b\nnext: 1\n") == #"{"key":["a","b"],"next":1}"#)
        #expect(json("- - a\n  - b\n- c\n") == #"[["a","b"],"c"]"#)
        #expect(json("a:\n  b:\n    c: d\n  e: f\ng: h\n") == #"{"a":{"b":{"c":"d"},"e":"f"},"g":"h"}"#)
        #expect(json("-\n  a: 1\n- \n") == #"[{"a":1},null]"#)
    }

    @Test func coreSchemaScalars() {
        #expect(json("[~, null, true, False, 012, +5, 0x1F, 0o17, 1.5, .5, 1., 1e3, .inf, yes, '1', \"true\", 1.10]")
                == #"[null,null,true,false,12,5,31,15,1.5,0.5,1.0,1e3,".inf","yes","1","true",1.10]"#)
        #expect(json("a:\nb: ~\n") == #"{"a":null,"b":null}"#)
        let doc = YAMLParser.parse("big: 12345678901234567890\n")
        #expect(doc.rawValue(doc.child(0, at: 0)) == "12345678901234567890")
    }

    @Test func quotedScalars() {
        #expect(json(#"a: "x\ty \u00e9 \"q\"""#) == #"{"a":"x\ty é \"q\""}"#)
        #expect(json("a: 'it''s'\n") == #"{"a":"it's"}"#)
        #expect(json("a: \"one\n  two\n\n  three\"\n") == #"{"a":"one two\nthree"}"#)
        #expect(json("\"quoted key\": 1\n'k': 2\n") == #"{"quoted key":1,"k":2}"#)
    }

    @Test func plainMultiline() {
        #expect(json("a: one\n  two\n\n  three\nb: x\n") == #"{"a":"one two\nthree","b":"x"}"#)
        #expect(json("url: http://example.com:8080/x\n") == #"{"url":"http://example.com:8080/x"}"#)
        #expect(json("a: b#c # comment\n") == #"{"a":"b#c"}"#)
    }

    @Test func blockScalars() {
        #expect(json("a: |\n  line 1\n  line 2\nb: 1\n") == #"{"a":"line 1\nline 2\n","b":1}"#)
        #expect(json("a: |-\n  x\n\n") == #"{"a":"x"}"#)
        #expect(json("a: |+\n  x\n\nb: 1\n") == #"{"a":"x\n\n","b":1}"#)
        #expect(json("a: >\n  one\n  two\n\n  three\n    more\n  four\n") == #"{"a":"one two\nthree\n  more\nfour\n"}"#)
        #expect(json("- |\n  text\n- x\n") == #"["text\n","x"]"#)
        #expect(json("a: |2\n    indented\n") == #"{"a":"  indented\n"}"#)
        #expect(json("a: |\n  x\n  # not a comment\n# comment\nb: 1\n") == #"{"a":"x\n# not a comment\n","b":1}"#)
    }

    @Test func flowCollections() {
        #expect(json("a: [1, 2, {b: c, d: [e]}]\n") == #"{"a":[1,2,{"b":"c","d":["e"]}]}"#)
        #expect(json("{\"a\": 1, \"b\": [true, null]}") == #"{"a":1,"b":[true,null]}"#)
        #expect(json("a: [\n  x,\n  y,   # comment\n]\n") == #"{"a":["x","y"]}"#)
        #expect(json("a: {x, y: }\n") == #"{"a":{"x":null,"y":null}}"#)
        #expect(json("[a: 1, b]") == #"[{"a":1},"b"]"#)
    }

    @Test func anchorsAndAliases() {
        let src = "base: &b\n  x: 1\n  y: 2\nother:\n  <<: *b\n  z: 3\nlist: [&v 5, *v]\n"
        #expect(json(src) == #"{"base":{"x":1,"y":2},"other":{"<<":{"x":1,"y":2},"z":3},"list":[5,5]}"#)
        let doc = YAMLParser.parse(src)
        let y = doc.yaml!
        let base = doc.child(0, at: 0)
        #expect(y.info[base].anchor == "b")
        let merge = doc.child(doc.child(0, at: 1), at: 0)
        #expect(y.info[merge].alias == "b")
        #expect(y.info[merge].anchor == nil)
        #expect(y.aliasCount == 2)
        #expect(errors("a: *nope\n") == ["1:yamlUnknownAlias"])
    }

    @Test func aliasBombIsCapped() {
        var lines = ["a: &a [x, x, x, x, x, x, x, x, x, x]"]
        var prev = "a"
        for k in 0..<9 {
            let name = "l\(k)"
            lines.append("\(name): &\(name) [" + Array(repeating: "*\(prev)", count: 10).joined(separator: ", ") + "]")
            prev = name
        }
        let doc = YAMLParser.parse(lines.joined(separator: "\n"))
        #expect(doc.isParsed)
        #expect(doc.nodeCount < 3_000_000)
    }

    @Test func tags() {
        #expect(json("a: !!str 12\nb: !Ref Foo\nc: !!int \"7\"\nd: !custom\n  x: 1\n") == #"{"a":"12","b":"Foo","c":7,"d":{"x":1}}"#)
        let doc = YAMLParser.parse("b: !Ref Foo\n")
        #expect(doc.yaml!.info[doc.child(0, at: 0)].tag == "!Ref")
    }

    @Test func documents() {
        #expect(json("a: 1\n---\nb: 2\n...\n--- x\n") == #"[{"a":1},{"b":2},"x"]"#)
        #expect(json("%YAML 1.2\n---\na: 1\n") == #"{"a":1}"#)
        #expect(json("# only a comment\n") == "null")
        #expect(json("") == "null")
        let doc = YAMLParser.parse("a: 1\n---\nb: 2\n")
        #expect(doc.yaml!.documentCount == 2)
    }

    @Test func comments() {
        let doc = YAMLParser.parse("# Header\nname: app # the name\n# about ports\nports:\n  - 80\n")
        let y = doc.yaml!
        let name = doc.child(0, at: 0)
        #expect(y.info[name].comment == "Header")
        #expect(y.info[name].lineComment == "the name")
        #expect(y.info[doc.child(0, at: 1)].comment == "about ports")
        #expect(doc.hasComments)
    }

    @Test func sourcePositions() {
        let doc = YAMLParser.parse("a: 1\nb:\n  c: [1, 2]\n  d: |\n    text\n")
        #expect(doc.line(doc.child(0, at: 0)) == 1)
        let b = doc.child(0, at: 1)
        #expect(doc.line(b) == 2)
        #expect(doc.line(doc.child(b, at: 1)) == 4)
        #expect(doc.path(doc.child(doc.child(b, at: 0), at: 1)) == [.key("b"), .key("c"), .index(1)])
    }

    @Test func errorsAreCollectedPerLine() {
        #expect(errors("a: 1\n  b: 2\nc: 3\n") == ["2:yamlBadIndentation"])
        #expect(errors("a: b: c\n") == ["1:yamlKeyNotAllowed"])
        #expect(errors("a: [1, 2\n") == ["1:unclosedBracket"])
        #expect(errors("a: \"open\n") == ["1:unclosedString"])
        #expect(errors("a:\n\t- x\n") == ["2:yamlTabIndentation"])
        #expect(errors("a: 1\njust text\nb: 2\n  bad: 3\nc: 4\n") == ["2:missingColon", "4:yamlBadIndentation"])
        #expect(errors("a: 1\n- x\n") == ["2:yamlListNotAllowed"])
        #expect(errors("a: @x\n") == ["1:yamlReservedIndicator"])
        #expect(errors("a: \"\\q\"\n") == ["1:invalidEscape"])
        #expect(errors("a: |x\n  y\n") == ["1:yamlBlockScalarHeader"])
        #expect(errors("a: 1\n---\nb: [\n---\nc: 1\n") == ["3:unclosedBracket"])
    }

    @Test func autoModeByExtension() {
        #expect(JSONParser.parse("a: 1", fileName: "x.yaml").mode == .yaml)
        #expect(JSONParser.parse("a: 1", fileName: "x.yml").mode == .yaml)
        #expect(JSONParser.parse("a: 1", fileName: "x.json").mode == .json)
        #expect(JSONParser.parse(#"{"a": 1}"#, choice: .yaml).isParsed)
    }

    @Test func emitsYAMLThatReadsBack() {
        let src = "name: app\nlist:\n  - a: 1\n    b: [x, \"y: z\"]\n  - - 1\n    - 2\n  - {}\ntext: |\n  one\n  two\nkeep: \"a\\n\\n\"\nodd: [\"yes\", \"\", \" lead\", \"- x\", \"#c\", \"12\", \"null\", \"a: b\"]\nempty: []\n"
        let doc = YAMLParser.parse(src)
        #expect(doc.isParsed)
        let out = YAMLEmitter.formatDocument(doc)
        #expect(out.hasPrefix("name: app\nlist:\n  - a: 1\n    b:\n      - x\n      - \"y: z\"\n  - - 1\n    - 2\n  - {}\ntext: |\n  one\n  two\n"))
        let again = YAMLParser.parse(out)
        #expect(JSONFormatter.formatDocument(again, minified: true) == JSONFormatter.formatDocument(doc, minified: true))
        let multi = YAMLParser.parse("a: 1\n---\n- b\n")
        #expect(YAMLEmitter.formatDocument(multi) == "---\na: 1\n---\n- b\n")
    }
}
