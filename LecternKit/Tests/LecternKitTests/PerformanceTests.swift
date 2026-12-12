import XCTest
import LecternKit

/// Parser performance on generated large inputs. The size is 2 MB by default so the suite stays quick;
/// set LECTERN_PERF_MB=50 to measure the 50 MB target from the plan.
final class PerformanceTests: XCTestCase {
    static var megabytes: Int { Int(ProcessInfo.processInfo.environment["LECTERN_PERF_MB"] ?? "") ?? 2 }

    static let json: [UInt8] = {
        var s = "{\"meta\":{\"generatedAt\":\"2026-12-09T11:03:27Z\",\"count\":0},\"data\":[\n"
        let target = megabytes * 1_000_000
        var i = 0
        while s.utf8.count < target {
            s += "{\"id\":\"ord_\(i)\",\"status\":\"shipped\",\"createdAt\":\"2026-12-08T09:12:44Z\",\"total\":\(Double(i) * 1.5),\"items\":[{\"sku\":\"A-\(i)\",\"qty\":2,\"price\":19.99},{\"sku\":\"B-\(i)\",\"qty\":1,\"price\":5}],\"customer\":{\"id\":\(i),\"name\":\"Customer \(i)\",\"email\":\"c\(i)@example.com\"},\"notes\":null,\"paid\":true},\n"
            i += 1
        }
        s += "{}]}"
        return Array(s.utf8)
    }()

    static let xml: [UInt8] = {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<catalog xmlns=\"urn:example:books\" updated=\"2026-12-09T09:15:00Z\">\n"
        let target = megabytes * 1_000_000
        var i = 0
        while s.utf8.count < target {
            s += "  <book id=\"bk-\(i)\" lang=\"en\" available=\"true\">\n    <title>Book number \(i)</title>\n    <author>Author \(i % 977)</author>\n    <published>1967-01-01</published>\n    <price currency=\"RUB\">\(i % 1000)</price>\n    <!-- note \(i) -->\n  </book>\n"
            i += 1
        }
        s += "</catalog>\n"
        return Array(s.utf8)
    }()

    private var options: XCTMeasureOptions {
        let o = XCTMeasureOptions()
        o.iterationCount = 3
        return o
    }

    func testJSONParse() {
        let bytes = Self.json
        measure(options: options) { XCTAssertTrue(JSONParser.parse(bytes: bytes).issues.isEmpty) }
    }

    func testJSONLexer() {
        let bytes = Self.json
        measure(options: options) { XCTAssertFalse(JSONLexer.tokens(bytes: bytes).isEmpty) }
    }

    func testXMLParse() {
        let bytes = Self.xml
        measure(options: options) { XCTAssertTrue(XMLTree.parse(bytes: bytes).issues.isEmpty) }
    }

    func testXMLLexer() {
        let bytes = Self.xml
        measure(options: options) { XCTAssertFalse(XMLLexer.tokens(bytes: bytes).isEmpty) }
    }

    func testSearch() {
        let text = String(decoding: Self.json, as: UTF8.self)
        measure(options: options) { XCTAssertFalse(SearchEngine.ranges(of: "Customer 4", in: text).isEmpty) }
    }
}

