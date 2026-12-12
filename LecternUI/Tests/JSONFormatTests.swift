import Testing
import Foundation
import AppKit
@testable import LecternUI

enum UISamples {
    static func url(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Samples").appendingPathComponent(name)
    }
    static func text(_ name: String) -> String { try! String(contentsOf: url(name), encoding: .utf8) }
}

@MainActor @Suite(.serialized) struct JSONFormatTests {
    func load(_ name: String) async -> (ReaderController<JSONFormat>, JSONFormat) {
        let url = UISamples.url(name)
        FileMemory.set(nil, url, "format")
        FileMemory.set(nil, url, "view")
        let shell = ShellState(family: .json, fileURL: url, text: UISamples.text(name))
        let c = ReaderController(format: JSONFormat(shell: shell))
        await c.initialLoad()
        return (c, c.format)
    }

    @Test func ordersDefaults() async throws {
        let (c, f) = await load("orders.json")
        let doc = try #require(f.doc)
        #expect(doc.isParsed)
        #expect(c.shell.contentMode == .structured)
        // meta and data expanded, plus the first order.
        let data = try #require(JSONPathQuery.parse("$.data").resolve(in: doc))
        let first = doc.child(data, at: 0)
        #expect(f.expanded.contains(data))
        #expect(f.expanded.contains(first))
        #expect(f.selection == [first])
        #expect(f.pathString(first) == "$.data[0]")
        #expect(f.isTableable(data))
        #expect(f.hasDates)
        #expect(f.statsText == "3 keys")
        #expect(f.topLevel.count == 3)
    }

    @Test func structureSidebarEntries() async throws {
        let (_, f) = await load("orders.json")
        let entries = f.structureEntries
        #expect(entries.map(\.label).prefix(3) == ["meta", "data", "[0]"])
        #expect(entries[2].sub == "ord_1042")
        #expect(f.autoMode == .json)
    }

    @Test func foldedTextKeepsLineNumbers() async throws {
        let (_, f) = await load("orders.json")
        let doc = try #require(f.doc)
        f.expanded = [doc.root!]
        let m = try #require(f.textModel())
        #expect(m.text == "{\n  \"meta\": { … },\n  \"data\": [ … ],\n  \"links\": { … }\n}\n")
        // meta takes 8 lines when expanded, data the rest.
        #expect(m.lineNumbers.first == 1)
        #expect(m.lineNumbers[2] == 10)
        #expect(m.folds[1] == true)
        let full = JSONTextModel.build(doc, expanded: Set(0..<doc.nodeCount), sortKeys: false, full: JSONTextModel.fullLineCounts(doc))
        #expect(m.lineNumbers.last == full.lineNumbers.last)
        #expect(full.text == JSONFormatter.formatDocument(doc) + "\n")
        #expect(full.folds.values.allSatisfy { !$0 })
    }

    @Test func searchExpandsAndCounts() async throws {
        let (c, f) = await load("orders.json")
        let doc = try #require(f.doc)
        f.perform(.collapseAll)
        c.shell.query = "ord_104"
        f.runSearch()
        #expect(c.shell.matchCount == 4)
        let data = try #require(JSONPathQuery.parse("$.data").resolve(in: doc))
        #expect(f.expanded.contains(data))
        #expect(f.hitCount(under: data) == 4)
        f.stepMatch(1)
        #expect(f.selection == [f.hits[1].node])
        c.shell.filterOnly = true
        f.runSearch()
        #expect(f.children(doc.root!).count == 1)
        c.shell.filterOnly = false
    }

    @Test func pathQueries() async throws {
        let (c, f) = await load("orders.json")
        c.shell.query = "$.data[1].customer.name"
        f.runSearch()
        #expect(c.shell.searchNote == "Return to go")
        #expect(f.submitSearch())
        #expect(f.pathString(f.focus!) == "$.data[1].customer.name")
        c.shell.query = "$.nope"
        f.runSearch()
        #expect(c.shell.searchNote == "No such path")
    }

    @Test func copyFormats() async throws {
        let (_, f) = await load("orders.json")
        let doc = try #require(f.doc)
        let name = try #require(JSONPathQuery.parse("$.data[0].customer.name").resolve(in: doc))
        let vip = try #require(JSONPathQuery.parse("$.data[0].customer.vip").resolve(in: doc))
        f.selection = [name, vip]
        f.perform(.copySelection)
        #expect(NSPasteboard.general.string(forType: .string) == "{\n  \"name\": \"Anna Kovaleva\",\n  \"vip\": true\n}")
        f.copyValue(name)
        #expect(NSPasteboard.general.string(forType: .string) == "Anna Kovaleva")
        f.setPathFormat(.jq)
        f.selection = [name]
        f.perform(.copyPath)
        #expect(NSPasteboard.general.string(forType: .string) == ".data[0].customer.name")
        f.setPathFormat(.jsonPath)
        let big = try #require(JSONPathQuery.parse("$.data[0].trackingId").resolve(in: doc))
        f.copyValue(big)
        #expect(NSPasteboard.general.string(forType: .string) == "9007199254740993")
    }

    @Test func yamlOpensAsTree() async throws {
        let (c, f) = await load("services.yaml")
        let doc = try #require(f.doc)
        #expect(doc.isParsed)
        #expect(f.isYAML)
        #expect(f.autoMode == .yaml)
        #expect(f.statsText == "2 documents")
        #expect(c.shell.contentMode == .structured)
        let root = try #require(doc.root)
        #expect(f.expanded.contains(doc.child(root, at: 0)))
        let image = try #require(JSONPathQuery.parse("$[0].services.web.image").resolve(in: doc))
        #expect(doc.stringValue(image) == "bookshop/web:2.4.1")
        #expect(doc.line(image) == 16)
        // Aliases are copies, marked on the row; same-line comments end the row.
        let merge = try #require(JSONPathQuery.parse("$[0].services.web['<<']").resolve(in: doc))
        #expect(f.yamlInfo(merge)?.alias == "defaults")
        #expect(f.anchorNode(for: merge) == JSONPathQuery.parse("$[0]['x-defaults']").resolve(in: doc))
        #expect(f.rowContent(merge).runs.contains { $0.text.hasPrefix("*defaults") })
        let port = try #require(JSONPathQuery.parse("$[0].services.web.ports[0]").resolve(in: doc))
        #expect(f.rowContent(port).runs.last?.text == "   # public port")
        let flags = try #require(JSONPathQuery.parse("$[0].services.api.environment.FEATURE_FLAGS").resolve(in: doc))
        #expect(doc.kind(flags) == .string)
        #expect(f.yamlInfo(flags)?.tag == "!!str")
        // Copy writes YAML; the copy menu also offers JSON.
        let web = try #require(JSONPathQuery.parse("$[0].services.web.healthcheck").resolve(in: doc))
        f.copyValue(web)
        #expect(NSPasteboard.general.string(forType: .string) == "test: curl -f http://localhost/health || exit 1\ninterval: 30s\n")
        f.copyPrimary()
        #expect(NSPasteboard.general.string(forType: .string)?.hasPrefix("---\nx-defaults:\n  restart: unless-stopped\n") == true)
        #expect(f.copyMenuItems().map(\.title).contains("Copy as JSON"))
        // The Text view is the YAML source; "Text As in File" is on and unavailable.
        var state = CommandState()
        f.fill(&state)
        #expect(state.rawText && !state.rawTextAvailable && state.isYAML)
        #expect(f.unfitChoices.isSuperset(of: [.json, .jsonc, .jsonLines]) || f.unfitChoices.isEmpty)
        c.perform(.contentMode(.text))
        let map = try #require(f.yamlTextMap())
        #expect(map.lineNode[15] == image)
        #expect(f.yamlLine(image) == 15)
        #expect(!f.canExpandAll && !f.canCollapseAll)
    }

    @Test func brokenYAMLListsEveryError() async throws {
        let (c, f) = await load("broken.yaml")
        #expect(!f.structuredAvailable)
        #expect(c.shell.contentMode == .text)
        #expect(f.issues.map(\.line) == [4, 6, 7, 8, 9, 10, 11])
        #expect(!f.canFix)
        #expect(f.errorActions.isEmpty)
    }

    @Test func brokenFileOffersFix() async throws {
        let (c, f) = await load("broken.json")
        #expect(!f.structuredAvailable)
        #expect(c.shell.contentMode == .text)
        #expect(f.issues.count == 2)
        #expect(f.canFix)
        #expect(f.fixCount == 2)
        c.perform(.fix)
        await c.reloadNow()
        #expect(f.structuredAvailable)
        #expect(c.shell.isDirty)
        #expect(c.shell.buffer.fixDescription?.count == 2)
        c.undoEdits()
        await c.reloadNow()
        #expect(!f.structuredAvailable)
        #expect(!c.shell.isDirty)
    }

    /// Fix, select the last node, Undo: the selection must not point past the broken document (crash in 1.0).
    @Test func undoAfterFixKeepsValidSelection() async throws {
        let (c, f) = await load("broken.json")
        c.perform(.fix)
        await c.reloadNow()
        let fixed = try #require(f.doc)
        f.select(fixed.nodeCount - 1)
        f.shell.inspectorShown = true
        c.undoEdits()
        await c.reloadNow()
        let doc = try #require(f.doc)
        #expect(!doc.isParsed)
        #expect(f.focus.map { $0 < doc.nodeCount } ?? true)
        #expect(f.selection.allSatisfy { $0 < doc.nodeCount })
        #expect(f.pathString(fixed.nodeCount + 5) == "")
    }

    /// Two parses in flight (Undo right after Fix): the older one must not win.
    @Test func newestReloadWins() async throws {
        let (c, f) = await load("broken.json")
        let broken = c.shell.buffer.text
        c.perform(.fix)
        let fixedText = c.shell.buffer.text
        async let first: Void = f.reload(fixedText)
        c.shell.buffer.undo()
        async let second: Void = f.reload(broken)
        _ = await (first, second)
        #expect(f.doc?.isParsed == false)
    }

    /// A wrong format (JSON Lines for an ordinary file) and back must not crash or keep stale nodes.
    @Test func wrongFormatAndBack() async throws {
        let (c, f) = await load("package.json")
        let doc = try #require(f.doc)
        f.select(doc.nodeCount - 1)
        f.setChoice(.jsonLines)
        await c.reloadNow()
        #expect(!f.structuredAvailable)
        #expect(f.focus.map { $0 < (f.doc?.nodeCount ?? 0) } ?? true)
        f.setChoice(.auto)
        await c.reloadNow()
        #expect(f.structuredAvailable)
        #expect(f.focus.map { $0 < (f.doc?.nodeCount ?? 0) } ?? true)
    }

    /// Formats that cannot read the file are disabled in the format menu.
    @Test func unfitFormatsAreDisabled() async throws {
        // One reload ran (generation 1); the check it started is awaited here directly.
        let (_, p) = await load("package.json")
        await p.checkChoices(UISamples.text("package.json"), known: (.json, true), generation: 1)
        #expect(p.unfitChoices == [.jsonLines])
        let (_, s) = await load("settings.jsonc")
        await s.checkChoices(UISamples.text("settings.jsonc"), known: (.jsonc, true), generation: 1)
        #expect(s.unfitChoices == [.json, .jsonLines])
        // A file no format reads keeps every choice.
        let (_, b) = await load("broken.json")
        await b.checkChoices(UISamples.text("broken.json"), known: (.json, false), generation: 1)
        #expect(b.unfitChoices.isEmpty)
    }

    /// Expand All and Collapse All are offered only when they would change something.
    @Test func foldCommandsFollowState() async throws {
        let (c, f) = await load("orders.json")
        #expect(f.canExpandAll)
        _ = f.perform(.expandAll)
        #expect(!f.canExpandAll)
        #expect(f.canCollapseAll)
        _ = f.perform(.collapseAll)
        #expect(!f.canCollapseAll)
        #expect(f.canExpandAll)
        f.setChoice(.jsonLines)
        await c.reloadNow()
        #expect(!f.canExpandAll && !f.canCollapseAll)
    }

    /// A big array lists every item in the structure, with fewer levels, instead of stopping part way.
    @Test func bigStructureKeepsEveryTopLevelItem() async throws {
        let items = (0..<500).map { i in
            "{\"name\":\"Chat \(i)\",\"account\":{\"id\":1},\"messages\":[" + (0..<6).map { _ in "{\"t\":1}" }.joined(separator: ",") + "]}"
        }
        let shell = ShellState(family: .json, fileURL: nil, text: "[" + items.joined(separator: ",") + "]")
        let c = ReaderController(format: JSONFormat(shell: shell))
        await c.initialLoad()
        let entries = c.format.structureEntries
        let top = entries.filter { $0.depth == 0 }
        #expect(top.count == 500)
        #expect(top.last?.sub == "Chat 499")
        #expect(entries.count < JSONFormat.structureLimit)
        #expect(entries.contains { $0.depth == 1 })
    }

    @Test func strictModeOffersJSONC() async throws {
        let (c, f) = await load("settings.jsonc")
        #expect(f.doc?.mode == .jsonc)
        f.setChoice(.json)
        await c.reloadNow()
        #expect(!f.structuredAvailable)
        #expect(f.errorActions.count == 1)
        f.setChoice(.auto)
        await c.reloadNow()
        #expect(f.structuredAvailable)
    }

    @Test func jsonLinesAndSortedKeys() async throws {
        let (_, f) = await load("events.jsonl")
        #expect(f.doc?.mode == .jsonLines)
        #expect(f.statsText == "5 lines")
        let (_, p) = await load("package.json")
        let doc = try #require(p.doc)
        p.sortKeys = true
        let keys = p.children(doc.root!).map { doc.keyText($0) }
        #expect(keys == keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        p.sortKeys = false
        UserDefaults.standard.removeObject(forKey: "jsonSortKeys")
    }

    @Test func expandCollapseAndToggle() async throws {
        let (_, f) = await load("orders.json")
        let doc = try #require(f.doc)
        f.perform(.expandAll)
        #expect(f.expanded.count == (0..<doc.nodeCount).filter { doc.isContainer($0) && doc.childCount($0) > 0 }.count)
        f.perform(.collapseAll)
        #expect(f.expanded == [doc.root!])
        let data = try #require(JSONPathQuery.parse("$.data").resolve(in: doc))
        f.toggle(data, recursive: true)
        #expect(f.expanded.contains(doc.child(doc.child(data, at: 0), at: 3)))
        f.toggle(data, recursive: true)
        #expect(!f.expanded.contains(data))
    }

    @Test func largeDocumentsSearchInTheBackground() async throws {
        var text = "["
        for i in 0..<40_000 { text += "{\"id\":\(i),\"name\":\"item \(i)\",\"tags\":[\"a\",\"b\"]},\n" }
        text += "{\"name\":\"needle here\"}]"
        let shell = ShellState(family: .json, fileURL: nil, text: text)
        let c = ReaderController(format: JSONFormat(shell: shell))
        await c.initialLoad()
        let f = c.format
        let doc = try #require(f.doc)
        #expect(doc.nodeCount >= JSONFormat.backgroundSearchNodes)
        // Typing again cancels the first search; only the newest one lands.
        f.shell.query = "item 1"
        f.runSearch()
        f.shell.query = "needle"
        f.runSearch()
        #expect(f.hits.isEmpty)
        for _ in 0..<200 where f.hits.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        #expect(f.hits.count == 1)
        #expect(f.shell.matchCount == 1)
        f.shell.query = ""
        f.runSearch()
        #expect(f.hits.isEmpty)
    }
}
