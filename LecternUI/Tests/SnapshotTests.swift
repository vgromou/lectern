import Testing
import AppKit
import SwiftUI
@testable import LecternUI

/// Renders reader windows offscreen. Always checks that the window lays out without
/// crashing; writes PNGs when LECTERN_SNAPSHOT_DIR is set (used for visual review).
@MainActor @Suite(.serialized) struct SnapshotTests {
    func render<F: ReaderFormat>(_ name: String, tag: String = "", family: DocumentFamily, size: CGSize = CGSize(width: 1180, height: 760),
                                 dark: Bool = false, configure: @escaping (F) -> Void = { _ in },
                                 make: @escaping (ShellState) -> F) async throws -> NSBitmapImageRep {
        let url = UISamples.url(name)
        let data = try Data(contentsOf: url)
        var format: F?
        let view = ReaderWindow(data: data, fileURL: url, family: family, write: { _ in }) { shell in
            let f = make(shell)
            format = f
            return f
        }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        window.contentView = host
        window.layoutIfNeeded()
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(50))
            window.contentView?.layoutSubtreeIfNeeded()
        }
        if let format { configure(format) }
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(50))
            window.contentView?.layoutSubtreeIfNeeded()
        }
        let content = try #require(window.contentView)
        let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        // Layer rendering also captures SwiftUI lists and scroll views, which cacheDisplay skips.
        if let layer = content.layer, let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            ctx.cgContext.translateBy(x: 0, y: content.bounds.height)
            ctx.cgContext.scaleBy(x: 1, y: -1)
            layer.render(in: ctx.cgContext)
        } else {
            content.cacheDisplay(in: content.bounds, to: rep)
        }
        if let dir = ProcessInfo.processInfo.environment["LECTERN_SNAPSHOT_DIR"] {
            func tables(_ v: NSView) -> [NSTableView] { (v as? NSTableView).map { [$0] } ?? v.subviews.flatMap(tables) }
            print("SNAPSHOT \(name)\(tag): tables", tables(content).map { "\(type(of: $0)) rows=\($0.numberOfRows) frame=\($0.frame) hidden=\($0.isHiddenOrHasHiddenAncestor) window=\($0.visibleRect)" })
            let file = URL(fileURLWithPath: dir).appendingPathComponent("\(name)\(tag)\(dark ? "-dark" : "").png")
            try rep.representation(using: .png, properties: [:])?.write(to: file)
        }
        window.close()
        return rep
    }

    @Test func jsonWindows() async throws {
        for name in ["orders.json", "broken.json", "settings.jsonc", "events.jsonl"] {
            FileMemory.set(nil, UISamples.url(name), "view")
            FileMemory.set(nil, UISamples.url(name), "format")
            let rep = try await render(name, family: .json) { JSONFormat(shell: $0) }
            #expect(rep.pixelsWide > 0)
        }
        _ = try await render("orders.json", family: .json, dark: true) { JSONFormat(shell: $0) }
    }

    @Test func yamlWindows() async throws {
        for name in ["services.yaml", "broken.yaml"] {
            FileMemory.set(nil, UISamples.url(name), "view")
            FileMemory.set(nil, UISamples.url(name), "format")
            let rep = try await render(name, family: .json) { JSONFormat(shell: $0) }
            #expect(rep.pixelsWide > 0)
        }
        _ = try await render("services.yaml", tag: "-text", family: .json, configure: { (f: JSONFormat) in
            _ = f.perform(.contentMode(.text))
        }) { JSONFormat(shell: $0) }
        FileMemory.set(nil, UISamples.url("services.yaml"), "view")
        _ = try await render("services.yaml", tag: "-alias", family: .json, dark: true, configure: { (f: JSONFormat) in
            if let doc = f.doc, let web = JSONPathQuery.parse("$[0].services.web").resolve(in: doc) {
                f.select(web)
                f.expanded.insert(doc.child(web, at: 0))
                f.expanded.insert(doc.child(web, at: 2))
            }
        }) { JSONFormat(shell: $0) }
    }

    @Test func xmlWindows() async throws {
        for name in ["catalog.xml", "feed.rss", "Info.plist", "broken.xml", "icon.svg"] {
            FileMemory.set(nil, UISamples.url(name), "view")
            FileMemory.set(nil, UISamples.url(name), "format")
            let rep = try await render(name, family: .xml) { XMLFormat(shell: $0) }
            #expect(rep.pixelsWide > 0)
        }
        _ = try await render("feed.rss", tag: "-text", family: .xml, configure: { (f: XMLFormat) in
            _ = f.perform(.contentMode(.text))
        }) { XMLFormat(shell: $0) }
        _ = try await render("catalog.xml", tag: "-table", family: .xml, configure: { (f: XMLFormat) in
            if let c = f.resolvePath("/catalog") { f.toggleTable(c) }
        }) { XMLFormat(shell: $0) }
    }

    @Test func markdownWindows() async throws {
        for name in ["git-guide.md", "api-handbook.md"] {
            FileMemory.set(nil, UISamples.url(name), "view")
            FileMemory.set(nil, UISamples.url(name), "dialect")
            let rep = try await render(name, family: .markdown) { MarkdownFormat(shell: $0) }
            #expect(rep.pixelsWide > 0)
        }
        _ = try await render("git-guide.md", tag: "-source", family: .markdown, configure: { (f: MarkdownFormat) in
            _ = f.perform(.contentMode(.text))
        }) { MarkdownFormat(shell: $0) }
        _ = try await render("git-guide.md", tag: "-results", family: .markdown, configure: { (f: MarkdownFormat) in
            _ = f.perform(.contentMode(.text))
            f.shell.sidebarMode = .results
            f.shell.query = "review"
            f.runSearch()
        }) { MarkdownFormat(shell: $0) }
        _ = try await render("git-guide.md", tag: "-commonmark", family: .markdown, configure: { (f: MarkdownFormat) in
            f.setDialect(.commonMark)
        }) { MarkdownFormat(shell: $0) }
        FileMemory.set(nil, UISamples.url("git-guide.md"), "view")
        FileMemory.set(nil, UISamples.url("git-guide.md"), "dialect")
    }

    @Test func quickLookPreviews() async throws {
        for (name, family) in [("orders.json", DocumentFamily.json), ("broken.json", .json), ("catalog.xml", .xml), ("broken.xml", .xml), ("git-guide.md", .markdown)] {
            let url = UISamples.url(name)
            let data = try Data(contentsOf: url)
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 640), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: QuickLookPreview.view(data: data, url: url, family: family))
            host.wantsLayer = true
            window.contentView = host
            for _ in 0..<(family == .markdown ? 50 : 25) {
                try await Task.sleep(for: .milliseconds(50))
                host.layoutSubtreeIfNeeded()
            }
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            if let layer = host.layer, let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                ctx.cgContext.translateBy(x: 0, y: host.bounds.height)
                ctx.cgContext.scaleBy(x: 1, y: -1)
                layer.render(in: ctx.cgContext)
            }
            #expect(rep.pixelsWide > 0)
            if let dir = ProcessInfo.processInfo.environment["LECTERN_SNAPSHOT_DIR"] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ql-\(name).png"))
            }
            window.close()
        }
    }

    @Test func jsonDetails() async throws {
        let orders = UISamples.url("orders.json")
        FileMemory.set(nil, orders, "view")
        func node(_ f: JSONFormat, _ path: String) -> Int { JSONPathQuery.parse(path).resolve(in: f.doc!)! }
        _ = try await render("orders.json", tag: "-inspector-date", family: .json, configure: { f in
            f.select(node(f, "$.data[0].createdAt"))
            f.shell.inspectorShown = true
        }) { JSONFormat(shell: $0) }
        _ = try await render("orders.json", tag: "-inspector-json", family: .json, configure: { f in
            f.select(node(f, "$.data[0].metadata"))
            f.shell.inspectorShown = true
        }) { JSONFormat(shell: $0) }
        _ = try await render("orders.json", tag: "-table", family: .json, configure: { f in
            let items = node(f, "$.data[0].items")
            f.setExpanded(items, true)
            f.tables.insert(items)
            f.select(items)
        }) { JSONFormat(shell: $0) }
        _ = try await render("orders.json", tag: "-text", family: .json, configure: { f in
            f.perform(.collapseAll)
            f.setExpanded(node(f, "$.data"), true)
            _ = f.perform(.contentMode(.text))
        }) { JSONFormat(shell: $0) }
        FileMemory.set(nil, orders, "view")
        _ = try await render("orders.json", tag: "-search", family: .json, configure: { f in
            f.shell.query = "ord_104"
            f.shell.sidebarMode = .results
            f.runSearch()
        }) { JSONFormat(shell: $0) }
        _ = try await render("settings.jsonc", tag: "-color", family: .json, configure: { f in
            f.select(node(f, "$['workbench.colorCustomizations']['statusBar.background']"))
            f.shell.inspectorShown = true
        }) { JSONFormat(shell: $0) }
        FileMemory.set(nil, orders, "view")
    }

    @Test func yamlPanels() async throws {
        let url = UISamples.url("services.yaml")
        FileMemory.set(nil, url, "view")
        FileMemory.set(nil, url, "format")
        let shell = ShellState(family: .json, fileURL: url, text: UISamples.text("services.yaml"))
        let c = ReaderController(format: JSONFormat(shell: shell))
        await c.initialLoad()
        let f = c.format
        for (tag, path) in [("alias", "$[0].services.web['<<']"), ("anchor", "$[0]['x-defaults']"), ("comment", "$[0].release.rollout"), ("block", "$[0].release.notes"), ("tag", "$[0].services.api.environment.FEATURE_FLAGS")] {
            f.select(JSONPathQuery.parse(path).resolve(in: f.doc!)!, reveal: false)
            let host = NSHostingView(rootView: JSONInspector(model: f).frame(width: 300, height: 640).background(.background))
            host.frame = CGRect(x: 0, y: 0, width: 300, height: 640)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let dir = ProcessInfo.processInfo.environment["LECTERN_SNAPSHOT_DIR"] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("panel-yaml-\(tag).png"))
            }
        }
    }

    /// Panels that live in the sidebar and inspector, rendered on their own
    /// (offscreen capture skips the split view's sidebar and inspector materials).
    @Test func jsonPanels() async throws {
        let url = UISamples.url("orders.json")
        FileMemory.set(nil, url, "view")
        let shell = ShellState(family: .json, fileURL: url, text: UISamples.text("orders.json"))
        let c = ReaderController(format: JSONFormat(shell: shell))
        await c.initialLoad()
        let f = c.format
        func node(_ p: String) -> Int { JSONPathQuery.parse(p).resolve(in: f.doc!)! }
        func shoot(_ tag: String, _ view: some View, size: CGSize) throws {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(.background))
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let dir = ProcessInfo.processInfo.environment["LECTERN_SNAPSHOT_DIR"] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("panel-\(tag).png"))
            }
        }
        for (tag, path) in [("date", "$.data[0].createdAt"), ("json", "$.data[0].metadata"), ("container", "$.data[0].items"), ("number", "$.data[0].trackingId"), ("url", "$.links.next"), ("image", "$.data[0].items[0].image")] {
            f.select(node(path), reveal: false)
            try shoot("inspector-\(tag)", JSONInspector(model: f), size: CGSize(width: 300, height: 640))
        }
        try shoot("structure", StructureSidebar(model: f), size: CGSize(width: 260, height: 640))
        shell.query = "ord_104"
        f.runSearch()
        try shoot("results", ResultsSidebar(model: f), size: CGSize(width: 260, height: 640))
    }
}
