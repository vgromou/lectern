import Testing
import Foundation
@testable import LecternKit

@Suite struct XMLParserTests {

    @Test func brokenXMLGolden() {
        let r = XMLSourceParser.parse(Fixtures.sample("broken.xml"))
        let got = r.issues.map { "\($0.line):\($0.column) \($0.length) \($0.kind.code)" }.joined(separator: "\n")
        #expect(got == Fixtures.golden("broken.xml.errors.txt").trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(r.issues[0].englishMessage == "Attribute value without quotes: port=\"8080\"")
        #expect(r.issues[4].kind == .closingTagCaseMismatch(closing: "User", opening: "user"))
    }

    @Test func samplesParseCleanly() {
        for name in ["catalog.xml", "feed.rss", "Info.plist", "icon.svg"] {
            let r = XMLSourceParser.parse(Fixtures.sample(name))
            #expect(r.issues.isEmpty, "\(name): \(r.issues.map(\.englishMessage))")
        }
    }

    @Test func declarationAndDoctype() {
        let r = XMLSourceParser.parse(Fixtures.sample("Info.plist"))
        #expect(r.declaration == XMLDeclarationInfo(version: "1.0", encoding: "UTF-8", standalone: nil))
        #expect(r.doctype.hasPrefix("<!DOCTYPE plist"))
    }

    @Test func entities() {
        let r = XMLSourceParser.parse("<!DOCTYPE a [<!ENTITY me \"Lectern\">]><a t=\"x &amp; y\">&lt;&#65;&#x42;&me;&nope;</a>")
        #expect(r.issues.map(\.kind) == [.unknownEntity("&nope;")])
        let a = r.document.children[0]
        #expect(a.attributes[0].value == "x & y")
        #expect(a.children[0].value == "<AB" + "Lectern&nope;")
    }

    @Test func recoveringErrors() {
        func kinds(_ s: String) -> [IssueKind] { XMLSourceParser.parse(s).issues.map(\.kind) }
        #expect(kinds("") == [.noRootElement])
        #expect(kinds("<a><!-- x -- y --></a>") == [.doubleHyphenInComment])
        #expect(kinds("<a><!-- x") == [.unclosedTag("a"), .unclosedXMLComment])
        #expect(kinds("<a><![CDATA[x</a>") == [.unclosedTag("a"), .unclosedCDATA])
        #expect(kinds("text<a/>") == [.textOutsideRoot])
        #expect(kinds("<a></b></a>") == [.extraClosingTag("b")])
        #expect(kinds("<a b></a>") == [.attributeWithoutValue("b")])
        #expect(kinds("<a b=\"1\"c=\"2\"/>") == [.missingSpaceBetweenAttributes])
        #expect(kinds("<a b=\"1></a>") == [.unclosedAttributeValue])
        #expect(kinds("<a/>\n<?xml version=\"1.0\"?>") == [.xmlDeclarationNotAtStart])
        #expect(kinds("<x:a/>") == [.undeclaredPrefix("x")])
        #expect(kinds("<a>]]></a>") == [.cdataEndInText])
        #expect(kinds("<a b=/>") == [.missingValueAfterEquals])
        #expect(kinds("<a><? x?></a>") == [.processingInstructionWithoutName])
        #expect(kinds("<a>&#xFFFFFFF;</a>") == [.invalidCharacterReference("&#xFFFFFFF;")])
        #expect(kinds("<a><!FOO></a>") == [.unknownMarkup])
        #expect(kinds("<a></a ") == [.expectedGreaterThan("a")])
    }

    @Test func namespaces() {
        let r = XMLSourceParser.parse(Fixtures.sample("catalog.xml"))
        let root = r.document.children.first { $0.kind == .element }!
        #expect(root.namespaceURI == "urn:example:books")
        let xsi = root.attributes.first { $0.name == "xsi:schemaLocation" }!
        #expect(xsi.prefix == "xsi")
        #expect(xsi.namespaceURI == "http://www.w3.org/2001/XMLSchema-instance")
    }
}

@Suite struct XMLTreeTests {

    @Test func shapesElements() {
        let t = XMLTree.parse("<?xml version=\"1.0\"?>\n<!-- c -->\n<a id=\"1\">\n  <b>  hi  </b>\n  <c/>\n  <d><![CDATA[x < y]]></d>\n  text <e>z</e>\n</a>")
        #expect(t.mode == .xml)
        let doc = t.root
        #expect(t.children(doc).map { t.node($0).kind } == [.comment, .element])
        let a = t.children(doc)[1]
        let kids = t.children(a)
        #expect(kids.map { t.displayName($0) } == ["@id", "b", "c", "d", "#text", "e"])
        #expect(t.node(kids[1]).value == "hi")
        #expect(t.node(kids[2]).isEmpty)
        #expect(t.node(kids[3]).isCDATA)
        #expect(t.node(kids[3]).value == "x < y")
        #expect(t.node(kids[4]).value == "text")
        #expect(t.elementCount == 5)
        #expect(t.maxDepth == 2)
    }

    @Test func xpathFormats() {
        let t = XMLTree.parse(Fixtures.sample("catalog.xml"))
        let catalog = t.children(t.root).first { t.node($0).kind == .element }!
        let books = t.children(catalog).filter { t.node($0).name == "book" }
        #expect(books.count >= 2)
        let title = t.children(books[1]).first { t.node($0).name == "title" }!
        let path = t.path(title)
        #expect(XMLPathFormat.xpath.format(path) == "/catalog/book[2]/title")
        #expect(XMLPathFormat.xpathIndexed.format(path) == "/catalog[1]/book[2]/title[1]")
        #expect(XMLPathFormat.css.format(path) == "catalog > book:nth-of-type(2) > title")
        let id = t.children(books[0]).first { t.node($0).kind == .attribute }!
        #expect(XMLPathFormat.xpath.format(t.path(id)) == "/catalog/book[1]/@id")
        #expect(XMLPathFormat.css.format(t.path(id)) == "catalog > book:nth-of-type(1)[id]")
        #expect(XMLPathFormat.xpath.format([]) == "/")
        #expect(XMLPathFormat.css.format([]) == ":root")
        #expect(XMLPathQuery.resolve("/catalog/book[2]/title", in: t) == title)
        #expect(XMLPathQuery.resolve("/catalog/book[1]/@id", in: t) == id)
        #expect(XMLPathQuery.resolve("/catalog/book[99]", in: t) == nil)
        #expect(XMLPathQuery.resolve("/", in: t) == nil)
        #expect(XMLPathQuery.resolve("/catalog/book[2]/title/text()", in: t) == title)
    }

    @Test func plistMode() {
        let t = XMLTree.parse(Fixtures.sample("Info.plist"))
        #expect(t.mode == .plist)
        #expect(t.hasPlistRoot)
        #expect(t.plistRootType == .dict)
        let kids = t.children(t.root)
        let id = kids.first { t.node($0).name == "CFBundleIdentifier" }!
        #expect(t.node(id).value == "app.lectern.xml")
        #expect(t.node(id).plistType == .string)
        let ver = kids.first { t.node($0).name == "CFBundleVersion" }!
        #expect(t.node(ver).plistType == .integer)
        #expect(XMLPathFormat.plistBuddy.format(t.path(id)) == ":CFBundleIdentifier")
        #expect(XMLPathFormat.keyPath.format(t.path(id)) == "CFBundleIdentifier")
        #expect(XMLPathFormat.swift.format(t.path(id)) == "[\"CFBundleIdentifier\"]")
        #expect(XMLPathQuery.resolve(":CFBundleIdentifier", in: t) == id)
        #expect(XMLPathFormat.plistBuddy.format([]) == ":")
        let asXML = XMLTree.parse(Fixtures.sample("Info.plist"), choice: .xml)
        #expect(asXML.mode == .xml)
        #expect(!XMLTree.parse(Fixtures.sample("catalog.xml")).hasPlistRoot)
    }

    @Test func plistArraysAndJSON() {
        let src = """
        <plist version="1.0"><dict>
          <key>a:b</key><array><integer>1</integer><real>2.5</real><true/><dict><key>k</key><date>2026-01-01T00:00:00Z</date></dict></array>
          <key>n</key><integer>12345678901234567890</integer>
        </dict></plist>
        """
        let t = XMLTree.parse(src)
        #expect(t.mode == .plist)
        let arr = t.children(t.root)[0]
        let inner = t.children(t.children(arr)[3])[0]
        #expect(XMLPathFormat.plistBuddy.format(t.path(inner)) == ":a\\:b:3:k")
        #expect(XMLPathFormat.keyPath.format(t.path(inner)) == "a:b.3.k")
        #expect(XMLPathFormat.swift.format(t.path(inner)) == "[\"a:b\"][3][\"k\"]")
        #expect(XMLPathQuery.resolve(":a\\:b:3:k", in: t) == inner)
        #expect(XMLSerializer.plistJSON(t, node: t.root) == """
        {
          "a:b": [
            1,
            2.5,
            true,
            {
              "k": "2026-01-01T00:00:00Z"
            }
          ],
          "n": 12345678901234567890
        }
        """)
    }

    @Test func serializes() {
        let t = XMLTree.parse("<a x=\"1 &amp; 2\"><b>t &lt; u</b><c/><!-- note --><d><![CDATA[raw]]></d></a>")
        let a = t.children(t.root)[0]
        #expect(XMLSerializer.format(t, node: a) == """
        <a x="1 &amp; 2">
          <b>t &lt; u</b>
          <c/>
          <!-- note -->
          <d><![CDATA[raw]]></d>
        </a>
        """)
        #expect(XMLSerializer.format(t, node: a, minified: true) == "<a x=\"1 &amp; 2\"><b>t &lt; u</b><c/><!-- note --><d><![CDATA[raw]]></d></a>")
        #expect(XMLSerializer.format(t, node: t.children(a)[0]) == "1 & 2")
    }
}

@Suite struct XMLLexerTests {
    @Test func classifies() {
        let toks = XMLLexer.tokens("<a xmlns=\"u\" b='1'>&amp;<!-- c --></a>")
        #expect(toks.map(\.kind) == [.punctuation, .tagName, .namespaceAttribute, .punctuation, .attributeValue, .attributeName, .punctuation, .attributeValue, .punctuation, .entity, .comment, .punctuation, .tagName, .punctuation])
    }
}

@Suite struct TextDecodingTests {
    @Test func decodesEncodings() {
        let cp = "<?xml version=\"1.0\" encoding=\"windows-1252\"?><a>Crème brûlée</a>"
        let data = cp.data(using: .windowsCP1252)!
        let t = TextDecoding.load(data, xml: true)
        #expect(t.encodingName == "windows-1252")
        #expect(!t.isAutomatic)
        #expect(t.string.contains("Crème brûlée"))
        let u16 = TextDecoding.load(Data([0xFF, 0xFE]) + "<a/>".data(using: .utf16LittleEndian)!, xml: true)
        #expect(u16.encodingName == "UTF-16LE")
        #expect(u16.string == "<a/>")
        let bin = try! PropertyListSerialization.data(fromPropertyList: ["k": 1], format: .binary, options: 0)
        let b = TextDecoding.load(bin, xml: true)
        #expect(b.wasBinaryPlist)
        #expect(XMLTree.parse(bytes: b.bytes).mode == .plist)
        #expect(TextDecoding.load(Data("{}".utf8)).encodingName == "UTF-8")
    }
}
