import Testing
import Foundation
@testable import LecternKit

@Suite struct ValueAnalyzerTests {

    @Test func isoDates() throws {
        let z = try #require(ValueAnalyzer.parseISO("2026-12-09T11:03:27Z"))
        #expect(z.fileOffsetMinutes == 0)
        #expect(z.date == Date(timeIntervalSince1970: 1_796_814_207))
        let msk = try #require(ValueAnalyzer.parseISO("2026-11-30T21:40:00+03:00"))
        #expect(msk.fileOffsetMinutes == 180)
        #expect(msk.date == Date(timeIntervalSince1970: 1_796_064_000))
        #expect(ValueAnalyzer.parseISO("2026-11-30T21:40-0500")?.fileOffsetMinutes == -300)
        let frac = try #require(ValueAnalyzer.parseISO("2026-01-01T00:00:00.5Z"))
        #expect(abs(frac.date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) - 0.5) < 0.001)
        let local = try #require(ValueAnalyzer.parseISO("2026-01-01T10:00"))
        #expect(local.fileOffsetMinutes == nil)
        #expect(ValueAnalyzer.parseISO("2026-13-01T10:00Z") == nil)
        #expect(ValueAnalyzer.parseISO("2026-02-30T10:00Z") == nil)
        #expect(ValueAnalyzer.parseISO("2026-01-01") == nil)
        #expect(ValueAnalyzer.parseISO("2026-01-01T10:00Zx") == nil)
    }

    @Test func rfc822Dates() throws {
        let d = try #require(ValueAnalyzer.parseRFC822("Tue, 09 Dec 2026 10:15:00 +0300"))
        #expect(d.fileOffsetMinutes == 180)
        #expect(d.source == .rfc822)
        #expect(d.date == Date(timeIntervalSince1970: 1_796_800_500))
        #expect(ValueAnalyzer.parseRFC822("9 Dec 2026 10:15 GMT")?.fileOffsetMinutes == 0)
        #expect(ValueAnalyzer.parseRFC822("Tue, 09 Foo 2026 10:15:00 +0300") == nil)
    }

    @Test func dateOnlyAndEpochs() {
        #expect(ValueAnalyzer.parseDateOnly("1967-01-01")?.source == .dateOnly)
        #expect(ValueAnalyzer.parseDateOnly("1967-1-01") == nil)
        #expect(ValueAnalyzer.parseEpoch("1796817807")?.source == .unixSeconds)
        #expect(ValueAnalyzer.parseEpoch("1796813913000")?.source == .unixMilliseconds)
        #expect(ValueAnalyzer.parseEpoch("42") == nil)
        #expect(ValueAnalyzer.parseEpoch("5000000000") == nil)
        #expect(ValueAnalyzer.analyze(number: "1796817807", key: "cacheExpires").date != nil)
        #expect(ValueAnalyzer.analyze(number: "1796817807", key: "total").date == nil)
        #expect(ValueAnalyzer.analyze(number: "184", key: "ms").date == nil)
        #expect(ValueAnalyzer.analyze(string: "1796817807", key: "created_at").date?.source == .unixSeconds)
    }

    @Test func timeKeys() {
        for k in ["ts", "ts_ms", "createdAt", "expires_at", "duration_ms", "cacheExpires", "updated", "date", "event_time", "lastLoginMs"] {
            #expect(ValueAnalyzer.isTimeKey(k), "\(k)")
        }
        for k in ["total", "id", "name", "price"] {
            #expect(!ValueAnalyzer.isTimeKey(k), "\(k)")
        }
    }

    @Test func colorsURLsMedia() throws {
        let c = try #require(ValueAnalyzer.parseColor("#0064D1"))
        #expect(c == RGBAColor(red: 0, green: 100, blue: 209, alpha: 1))
        #expect(c.hsl == (211, 100, 41))
        #expect(ValueAnalyzer.parseColor("#fff") == RGBAColor(red: 255, green: 255, blue: 255, alpha: 1))
        #expect(ValueAnalyzer.parseColor("#FF000080")?.alpha == 128.0 / 255)
        #expect(ValueAnalyzer.parseColor("#12345") == nil)
        #expect(ValueAnalyzer.parseColor("red") == nil)
        #expect(ValueAnalyzer.analyze(string: "https://lectern.app/docs").url != nil)
        #expect(ValueAnalyzer.analyze(string: "ftp://x").url == nil)
        #expect(ValueAnalyzer.analyze(string: "images/mug.png").media == .image)
        #expect(ValueAnalyzer.analyze(string: "media/unboxing.mp4").media == .video)
        #expect(ValueAnalyzer.analyze(string: "{\"a\":1}").embeddedJSON)
        #expect(!ValueAnalyzer.analyze(string: "{not json}").embeddedJSON)
        #expect(ValueAnalyzer.analyze(string: "hello").isEmpty)
    }

    @Test func offsetLabels() {
        #expect(DateInfo.offsetLabel(0) == "UTC")
        #expect(DateInfo.offsetLabel(180) == "UTC+03:00")
        #expect(DateInfo.offsetLabel(-330) == "UTC−05:30")
    }

    @Test func numbers() {
        #expect(NumberText.isUnsafeInteger("9007199254740993"))
        #expect(!NumberText.isUnsafeInteger("9007199254740991"))
        #expect(NumberText.isUnsafeInteger("-12345678901234567"))
        #expect(!NumberText.isUnsafeInteger("1.5"))
        #expect(NumberText.asDouble("9007199254740993") == "9007199254740992")
    }
}

@Suite struct SearchEngineTests {

    @Test func jsonSearchScopes() {
        let doc = JSONParser.parse(#"{"order": {"id": "ord_1042", "note": "Order ORD"}, "orders": []}"#)
        let all = SearchEngine.search(doc, query: "ord", scope: .all)
        #expect(all.count == 5)
        #expect(SearchEngine.search(doc, query: "ord", scope: .keys).count == 2)
        #expect(SearchEngine.search(doc, query: "ord", scope: .values).count == 3)
        #expect(SearchEngine.search(doc, query: "o", scope: .all).isEmpty)
        #expect(SearchEngine.search(doc, query: "$.order", scope: .all).isEmpty)
        let note = all.filter { $0.field == .value && doc.keyText($0.node) == "note" }
        #expect(note.map(\.range) == [NSRange(location: 0, length: 3), NSRange(location: 6, length: 3)])
    }

    @Test func documentOrderAndAncestors() {
        let doc = JSONParser.parse(#"{"a": {"b": {"c": "xx"}}, "d": "xx"}"#)
        let hits = SearchEngine.search(doc, query: "xx", scope: .values)
        #expect(hits.map { doc.keyText($0.node) } == ["c", "d"])
        let exp = SearchEngine.ancestorsToExpand(hits, parent: doc.parent)
        #expect(exp == [doc.child(0, at: 0), doc.child(doc.child(0, at: 0), at: 0)])
    }

    @Test func sortedKeysOrder() {
        let doc = JSONParser.parse(#"{"b": "xx", "a": "xx"}"#)
        #expect(SearchEngine.search(doc, query: "xx", scope: .all, sortedKeys: true).map { doc.keyText($0.node) } == ["a", "b"])
    }

    @Test func xmlSearch() {
        let t = XMLTree.parse("<books><book id=\"bk-1\"><title>Book of books</title></book><!-- book --></books>")
        #expect(SearchEngine.search(t, query: "book", scope: .keys).count == 2)
        #expect(SearchEngine.search(t, query: "book", scope: .values).count == 3)
        #expect(SearchEngine.search(t, query: "book", scope: .values, hideComments: true).count == 2)
        #expect(SearchEngine.search(t, query: "/books", scope: .all).isEmpty)
    }

    @Test func textSearchByTokenClass() {
        let text = "{\n  \"name\": \"name\"\n}"
        let toks = JSONLexer.tokens(text)
        let keyHits = SearchEngine.search(text: text, tokens: toks, query: "name", scope: .keys, keyKinds: [.key], valueKinds: [.string, .number, .literal])
        #expect(keyHits.map(\.range.location) == [5])
        #expect(keyHits.first?.line == 2)
        let valHits = SearchEngine.search(text: text, tokens: toks, query: "name", scope: .values, keyKinds: [.key], valueKinds: [.string])
        #expect(valHits.map(\.range.location) == [13])
        #expect(SearchEngine.search(text: text, tokens: toks, query: "NAME", scope: .all, keyKinds: [], valueKinds: []).count == 2)
    }
}
