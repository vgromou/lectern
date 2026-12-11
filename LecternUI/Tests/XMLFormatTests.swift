import Testing
import Foundation
import AppKit
@testable import LecternUI

@MainActor @Suite(.serialized) struct XMLFormatTests {
    func load(_ name: String) async -> (ReaderController<XMLFormat>, XMLFormat) {
        let url = UISamples.url(name)
        FileMemory.set(nil, url, "format")
        FileMemory.set(nil, url, "view")
        UserDefaults.standard.removeObject(forKey: "xmlShowComments")
        UserDefaults.standard.removeObject(forKey: "xmlPathFormat")
        UserDefaults.standard.removeObject(forKey: "plistPathFormat")
        let shell = ShellState(family: .xml, fileURL: url, text: UISamples.text(name))
        let c = ReaderController(format: XMLFormat(shell: shell))
        await c.initialLoad()
        return (c, c.format)
    }

    func node(_ f: XMLFormat, _ path: String) throws -> Int {
        try #require(f.resolvePath(path))
    }

    func text(_ c: RowContent) -> String { c.runs.map(\.text).joined() }

    @Test func feedDefaults() async throws {
        let (c, f) = await load("feed.rss")
        let tree = try #require(f.tree)
        #expect(tree.isParsed)
        #expect(!f.isPlist)
        #expect(c.shell.contentMode == .structured)
        let rss = try node(f, "/rss")
        let channel = try node(f, "/rss/channel")
        let item1 = try node(f, "/rss/channel/item[1]")
        let item2 = try node(f, "/rss/channel/item[2]")
        // rss, channel and the first of the repeated items are open; the first record is selected.
        #expect(f.expanded.contains(rss))
        #expect(f.expanded.contains(channel))
        #expect(f.expanded.contains(item1))
        #expect(!f.expanded.contains(item2))
        #expect(f.selection == [item1])
        #expect(f.records(channel).count >= 2)
        #expect(f.isTableable(channel))
        #expect(f.hasDates)
        #expect(f.pathString(item1) == "/rss/channel/item[1]")
        f.setPathFormat(.css)
        #expect(f.pathString(item1) == "rss > channel > item:nth-of-type(1)")
        f.setPathFormat(.xpath)
    }

    @Test func rowsShowAttributesTextAndComments() async throws {
        let (_, f) = await load("feed.rss")
        let tree = try #require(f.tree)
        let rss = try node(f, "/rss")
        let version = try node(f, "/rss/@version")
        let atom = try node(f, "/rss/@xmlns:atom")
        #expect(text(f.rowContent(version)) == "@version \"2.0\"")
        #expect(f.rowContent(version).typeName == "attribute")
        #expect(f.rowContent(atom).runs[1].role == .secondary)
        #expect(f.rowContent(atom).typeName == "namespace")
        let title = try node(f, "/rss/channel/title")
        #expect(text(f.rowContent(title)) == "title  Developer Notes")
        // Folded element: attributes and child names in the preview, element count as the hint.
        f.setExpanded(rss, false)
        let folded = f.rowContent(rss)
        #expect(text(folded).contains("version=\"2.0\""))
        #expect(folded.hint == "1 element" || folded.hint == "1 elements")
        // CDATA hint and a comment row.
        let desc = try node(f, "/rss/channel/item[1]/description")
        #expect(f.rowContent(desc).hint == "CDATA")
        let channel = try node(f, "/rss/channel")
        let comment = try #require(tree.children(channel).first { tree.node($0).kind == .comment })
        #expect(text(f.rowContent(comment)).hasPrefix("<!-- Posts"))
        #expect(f.children(channel).contains(comment))
        _ = f.perform(.toggleComments)
        #expect(!f.children(channel).contains(comment))
        _ = f.perform(.toggleComments)
        // Dates get a hint; prefixed names show the prefix dimmed.
        let pub = try node(f, "/rss/channel/item[1]/pubDate")
        #expect(f.rowContent(pub).hintIsDate)
        let creator = try node(f, "/rss/channel/item[1]/dc:creator")
        #expect(f.rowContent(creator).runs.first?.text == "dc:")
    }

    @Test func tableReplacesRecordsInPlace() async throws {
        let (_, f) = await load("feed.rss")
        let channel = try node(f, "/rss/channel")
        let before = f.outlineChildren(channel)
        f.toggleTable(channel)
        let after = f.outlineChildren(channel)
        let recs = f.records(channel)
        #expect(after.count == before.count - recs.count + 1)
        let firstRecord = try #require(before.firstIndex(of: .node(recs[0])))
        #expect(after[firstRecord] == .table(channel))
        #expect(f.tableRows(channel).first?.label == "1")
        let cols = f.tableColumns(channel)
        #expect(cols.prefix(3) == ["title", "link", "guid"])
        let cell = try #require(f.tableCell(row: recs[0], column: "title"))
        #expect(cell.text == "Liquid Glass in SwiftUI: toolbars without hacks")
        let date = try #require(f.tableCell(row: recs[0], column: "pubDate"))
        #expect(date.help.hasPrefix("Thu, 10 Dec 2026"))
    }

    @Test func catalogNamespacesAndInspector() async throws {
        let (_, f) = await load("catalog.xml")
        let tree = try #require(f.tree)
        let catalog = try node(f, "/catalog")
        let book = try node(f, "/catalog/book[1]")
        #expect(f.selection == [book])
        #expect(tree.node(book).namespaceURI == "urn:example:books")
        #expect(f.statsText == "25 elements")
        #expect(f.tableColumns(catalog).prefix(4) == ["@id", "@lang", "@available", "title"])
        let entries = f.structureEntries
        #expect(entries.map(\.label).prefix(2) == ["catalog", "book"])
        #expect(entries[1].sub == "bk-101")
        #expect(entries[1].depth == 1)
        #expect(f.depthInside(catalog) == 2)
    }

    @Test func foldedTextKeepsLineNumbers() async throws {
        let (_, f) = await load("catalog.xml")
        let catalog = try node(f, "/catalog")
        f.expanded = [catalog]
        let m = try #require(f.textModel())
        let lines = m.text.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines[0] == "<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        #expect(lines[2].hasPrefix("  <book id=\"bk-101\" lang=\"ru\" available=\"true\">…</book>"))
        #expect(lines[2].hasSuffix("5 nodes"))
        // Each folded book stands for 7 lines.
        #expect(Array(m.lineNumbers.prefix(4)) == [1, 2, 3, 10])
        #expect(m.folds[2] == true)
        #expect(m.notes.count == 4)
        f.perform(.expandAll)
        let full = try #require(f.textModel())
        #expect(full.lineNumbers == Array(1...full.lineNumbers.count))
        #expect(full.lineNumbers.last == m.lineNumbers.last)
        #expect(full.folds.values.allSatisfy { !$0 })
    }

    @Test func searchAndPaths() async throws {
        let (c, f) = await load("catalog.xml")
        _ = f.perform(.collapseAll)
        c.shell.query = "kleppmann"
        f.runSearch()
        #expect(f.hits.count == 1)
        let author = try node(f, "/catalog/book[4]/author")
        #expect(f.hits.first?.node == author)
        #expect(f.expanded.contains(try node(f, "/catalog/book[4]")))
        #expect(f.focus == author)
        c.shell.filterOnly = true
        f.runSearch()
        #expect(f.children(try node(f, "/catalog")).count == 1)
        c.shell.filterOnly = false
        c.shell.query = "/catalog/book[2]/@id"
        f.runSearch()
        #expect(c.shell.searchNote == "Return to go")
        #expect(f.submitSearch())
        #expect(f.focus == (try node(f, "/catalog/book[2]/@id")))
        c.shell.query = "/catalog/nothing"
        f.runSearch()
        #expect(c.shell.searchNote == "No such path")
    }

    @Test func copyFormats() async throws {
        let (c, f) = await load("catalog.xml")
        let id = try node(f, "/catalog/book[1]/@id")
        let title = try node(f, "/catalog/book[1]/title")
        f.copyValue(id)
        #expect(NSPasteboard.general.string(forType: .string) == "bk-101")
        f.selection = [id, title]
        f.copySelection()
        #expect(NSPasteboard.general.string(forType: .string) == "id=\"bk-101\"\n<title>The Master and Margarita</title>")
        f.selection = [try node(f, "/catalog/book[1]/price")]
        f.copySelection()
        #expect(NSPasteboard.general.string(forType: .string) == "890")
        _ = f.perform(.copyWholeMinified)
        #expect(NSPasteboard.general.string(forType: .string)?.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?><catalog") == true)
        _ = c
    }

    @Test func propertyList() async throws {
        let (c, f) = await load("Info.plist")
        let tree = try #require(f.tree)
        #expect(f.isPlist)
        #expect(f.searchPrompt == "Key, value or :path")
        let types = try node(f, ":CFBundleDocumentTypes")
        let first = try node(f, ":CFBundleDocumentTypes:0")
        #expect(f.expanded.contains(types))
        #expect(f.expanded.contains(first))
        #expect(f.selection == [first])
        #expect(f.pathString(first) == ":CFBundleDocumentTypes:0")
        #expect(try node(f, "/CFBundleDocumentTypes/0") == first)
        let version = try node(f, ":CFBundleVersion")
        let row = f.rowContent(version)
        #expect(text(row) == "CFBundleVersion:  42")
        #expect(row.typeName == "integer")
        #expect(f.rowContent(types).hint.hasSuffix("items") || f.rowContent(types).hint.hasSuffix("item"))
        #expect(f.rowContent(first).runs.first?.text == "0")
        #expect(f.statsText.hasSuffix("keys"))
        // Text view shows the file as written; Copy as JSON gives JSON.
        #expect(f.textModel() == nil)
        _ = f.perform(.copyPlistAsJSON)
        let json = try #require(NSPasteboard.general.string(forType: .string))
        #expect(json.hasPrefix("{\n  \"CFBundleIdentifier\": \"app.lectern.xml\""))
        var state = CommandState()
        f.fill(&state)
        #expect(state.isPlist && !state.rawTextAvailable)
        // Switching to XML shows elements.
        f.setChoice(.xml)
        try await Task.sleep(for: .milliseconds(300))
        #expect(f.tree?.mode == .xml)
        #expect(tree.hasPlistRoot)
        _ = c
    }

    @Test func brokenFileShowsAllErrors() async throws {
        let (c, f) = await load("broken.xml")
        #expect(!f.structuredAvailable)
        #expect(f.issues.count >= 3)
        #expect(c.shell.contentMode == .text)
        #expect(!f.rawDecorations.issues.isEmpty)
        #expect(f.copyMenuItems().first?.isEnabled == false)
    }
}
