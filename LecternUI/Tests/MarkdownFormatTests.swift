import Testing
import AppKit
import WebKit
@testable import LecternUI

@MainActor @Suite(.serialized) struct MarkdownFormatTests {
    func load(_ name: String, dialect: MarkdownDialect? = nil) async -> MarkdownFormat {
        let url = UISamples.url(name)
        FileMemory.set(dialect?.rawValue, url, "dialect")
        FileMemory.setDictionary([:], url, "langs")
        let text = UISamples.text(name)
        let shell = ShellState(family: .markdown, fileURL: url, text: text)
        let f = MarkdownFormat(shell: shell)
        await f.reload(text)
        await f.renderer.settle()
        return f
    }

    /// Waits until every diagram block has finished (rendered or failed), up to 15 s.
    func waitForDiagrams(_ f: MarkdownFormat) async -> [[String: Any]] {
        var states: [[String: Any]] = []
        for _ in 0..<150 {
            states = await f.renderer.diagramStates()
            let pending = states.filter { !($0["ok"] as? Bool ?? false) && !($0["failed"] as? Bool ?? false) }
            if !states.isEmpty && pending.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return states
    }

    @Test func gitGuideRendersEverything() async throws {
        let f = await load("git-guide.md")
        #expect(f.renderer.isReady)
        let headings = await f.renderer.call("return Array.from(document.querySelectorAll('#doc h1,#doc h2,#doc h3')).map(h => h.id)") as? [String]
        #expect(headings == f.analysis.headings.filter { $0.level <= 3 }.map(\.slug))
        // Front matter card, alerts, issue link, wiki link, highlight, table, task list, details, footnote, spoiler.
        let counts = await f.renderer.call("""
            const q = (s) => document.querySelectorAll('#doc ' + s).length;
            return { props: q('dl.props'), alerts: q('.markdown-alert'), issue: q('.issue'), wiki: q('.wikilink'), mark: q('mark'),
                     table: q('table'), tasks: q('.task-list-item'), details: q('details'), fn: q('.footnotes li'), spoiler: q('.spoiler'),
                     code: q('figure.code'), auto: q('.badge') }
            """) as? [String: Int]
        let c = try #require(counts)
        #expect(c["props"] == 1)
        #expect(c["alerts"] == 2)
        #expect(c["issue"] == 1)
        #expect(c["wiki"] == 1)
        #expect((c["mark"] ?? 0) >= 2)
        #expect(c["table"] == 1)
        #expect(c["tasks"] == 3)
        #expect(c["details"] == 1)
        #expect(c["fn"] == 1)
        #expect(c["spoiler"] == 1)
        #expect(c["code"] == 8)
        let states = await waitForDiagrams(f)
        let kinds = states.compactMap { $0["kind"] as? String }
        #expect(kinds.filter { $0 == "mermaid" }.count == 2)
        #expect(kinds.contains("math"))
        #expect(kinds.contains("plantuml"))
        for s in states where s["kind"] as? String != "plantuml" {
            #expect(s["ok"] as? Bool == true, "\(s)")
        }
    }

    @Test func detectsLanguagesAndRemembersManualChoice() async throws {
        let f = await load("git-guide.md")
        let langs = await f.renderer.call("return Array.from(document.querySelectorAll('figure.code .lang')).map(b => b.textContent)") as? [String]
        let l = try #require(langs)
        #expect(l.contains("Python"))
        #expect(l.contains("YAML"))
        #expect(l.contains("Bash"))
        // Pick a language by hand for the Python block.
        let fence = try #require(MarkdownFences.scan(f.text).first { $0.code.contains("PATTERN") })
        f.setLanguage("ruby", for: fence.key)
        #expect(FileMemory.dictionary(f.shell.fileURL, "langs")[fence.key] == "ruby")
        f.render(keepPosition: false)
        await f.renderer.settle()
        let badges = await f.renderer.call("return Array.from(document.querySelectorAll('figure.code')).filter(x => x.querySelector('.lang').textContent === 'Ruby').map(x => x.querySelector('.badge').textContent)") as? [String]
        #expect(badges == ["manual"])
        f.setLanguage(nil, for: fence.key)
    }

    @Test func dialectsChangeWhatRenders() async throws {
        let f = await load("git-guide.md", dialect: .commonMark)
        #expect(f.dialect == .commonMark)
        #expect(!f.unrecognized.isEmpty)
        #expect(f.dialectNote.hasPrefix("In this dialect these aren’t recognized:"))
        let c = await f.renderer.call("return { table: document.querySelectorAll('#doc table').length, alerts: document.querySelectorAll('.markdown-alert').length, code: document.querySelectorAll('figure.code').length }") as? [String: Int]
        #expect(c?["table"] == 0)
        #expect(c?["alerts"] == 0)
        #expect(c?["code"] == 8)
        f.setDialect(.auto)
        await f.renderer.settle()
        #expect(f.dialectNote.hasPrefix("Auto: found constructs from GitHub (GFM), Obsidian, YouTrack"))
        #expect(FileMemory.string(f.shell.fileURL, "dialect") == nil)
    }

    @Test func tableOfContentsAndStats() async throws {
        let f = await load("git-guide.md")
        let toc = f.tocEntries
        #expect(toc.first?.title == "Branches")
        #expect(toc.contains { $0.title == "Branch names" && $0.level == 3 })
        #expect(f.statsText.hasSuffix("min read"))
        #expect(f.outlineTitle == "Contents")
        let long = await load("api-handbook.md")
        #expect(long.tocEntries.count > 40)
    }

    @Test func searchesRenderedTextAndCode() async throws {
        let f = await load("git-guide.md")
        f.shell.query = "commit"
        f.runSearch()
        for _ in 0..<50 where f.shell.matchCount == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(f.shell.matchCount > 5)
        #expect(!f.hits.isEmpty)
        #expect(f.sectionHits["h-commits"] != nil)
        // The same query in the source view counts the raw text.
        _ = f.perform(.contentMode(.text))
        #expect(f.shell.contentMode == .text)
        #expect(f.shell.matchCount > 5)
        #expect(f.hits.first?.hit.lowercased() == "commit")
        _ = f.perform(.contentMode(.structured))
        f.shell.query = ""
        f.runSearch()
        #expect(f.shell.matchCount == 0)
    }

    @Test func sourceHighlightsCodeByLanguage() {
        let text = UISamples.text("git-guide.md")
        let tokens = CodeHighlighter.shared.decorate(markdown: text)
        let ns = text as NSString
        let def = ns.range(of: "def main")
        #expect(tokens.contains { $0.kind == .codeKeyword && $0.range.location == def.location })
        // Fenced code is no longer one red run.
        #expect(!tokens.contains { $0.kind == .inlineCode && NSLocationInRange(def.location, $0.range) })
    }

    @Test func copyFormats() async throws {
        let f = await load("git-guide.md")
        f.copyMarkdown()
        #expect(NSPasteboard.general.string(forType: .string) == f.shell.buffer.text)
        let plain = await f.renderer.plainText()
        #expect(plain?.contains("Git Guide for the Team") == true)
        #expect(plain?.contains("```") == false)
        let html = await f.renderer.html()
        #expect(html?.contains("<h1") == true)
        #expect(html?.contains("code-head") == false)
    }

    @Test func plantUMLEncoding() {
        // Example from the PlantUML text encoding documentation round trip: the prefix is stable for deflate output.
        let url = PlantUML.serverURL("@startuml\nBob -> Alice : hello\n@enduml", server: "https://www.plantuml.com/plantuml/")
        #expect(url?.absoluteString.hasPrefix("https://www.plantuml.com/plantuml/svg/") == true)
        #expect(PlantUML.encode64(Data([0, 0, 0])) == "0000")
        #expect(PlantUML.encode64(Data([255, 255, 255])) == "____")
    }

    @Test func dialectExtras() async throws {
        let text = """
        # Doc

        [[_TOC_]]

        ## One

        > [!info]- Folded callout
        > Body

        !!! warning "Careful"
            MkDocs admonition body.

        ::: tip
        Docusaurus tip.
        :::

        ::: mermaid
        graph TD
          A --> B
        :::

        Inline $a^2 + b^2$ math, ||hidden|| text, H~2~O and ![img](pic.png){width=25%}.

        ### Two

        $$
        E = mc^2
        $$
        """
        let shell = ShellState(family: .markdown, fileURL: nil, text: text)
        let f = MarkdownFormat(shell: shell)
        await f.reload(text)
        await f.renderer.settle()
        let c = await f.renderer.call("""
            const q = (s) => document.querySelectorAll('#doc ' + s).length;
            return { toc: q('nav.toc li'), alert: q('.markdown-alert-info'), adm: q('.admonition-warning'), tip: q('.admonition-tip'),
                     mermaid: q('figure.code[data-view="diagram"]'), spoiler: q('.spoiler'), sub: q('sub'),
                     pct: Array.from(document.querySelectorAll('#doc img')).filter(i => i.style.width === '25%').length,
                     title: (document.querySelector('.markdown-alert-title') || {}).textContent || '' }
            """) as? [String: Any]
        let r = try #require(c)
        #expect(r["toc"] as? Int == 2)
        #expect(r["alert"] as? Int == 1)
        #expect((r["title"] as? String)?.contains("Folded callout") == true)
        #expect(r["adm"] as? Int == 1)
        #expect(r["tip"] as? Int == 1)
        #expect(r["mermaid"] as? Int == 2)
        #expect(r["spoiler"] as? Int == 1)
        #expect(r["sub"] as? Int == 1)
        #expect(r["pct"] as? Int == 1)
        let states = await waitForDiagrams(f)
        #expect(states.filter { $0["ok"] as? Bool == true }.count == 2)
        let inline = await f.renderer.call("return document.querySelectorAll('#doc .math-inline .katex').length") as? Int
        #expect(inline == 1)
    }

    /// Writes the rendered pages as PNGs for visual review when LECTERN_SNAPSHOT_DIR is set.
    @Test func renderedSnapshots() async throws {
        guard let dir = ProcessInfo.processInfo.environment["LECTERN_SNAPSHOT_DIR"] else { return }
        for dark in [false, true] {
            NSApp?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let f = await load("git-guide.md")
            _ = await waitForDiagrams(f)
            try await Task.sleep(for: .milliseconds(300))
            let data = try await f.renderer.page.exported(as: .image(region: .contents, snapshotWidth: 1000))
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("git-guide-rendered\(dark ? "-dark" : "").png"))
        }
        NSApp?.appearance = nil
    }
}
