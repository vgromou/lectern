import Testing
import Foundation
@testable import LecternKit

@Suite struct MarkdownAnalysisTests {

    @Test func gitGuideOutline() {
        let a = MarkdownAnalysis.analyze(Fixtures.sample("git-guide.md"))
        #expect(a.headings.count == 10)
        #expect(a.headings[0].level == 1)
        #expect(a.headings[0].title == "Git Guide for the Team")
        #expect(a.headings[0].line == 7)
        #expect(a.headings[0].slug == "h-git-guide-for-the-team")
        #expect(a.headings[1].slug == "h-branches")
        #expect(a.frontMatter.count == 3)
        #expect(a.frontMatter[0].key == "author")
        #expect(a.frontMatterLineCount == 5)
        #expect(a.wordCount > 150)
        #expect(a.readingMinutes >= 1)
    }

    @Test func gitGuideCodeBlocks() {
        let a = MarkdownAnalysis.analyze(Fixtures.sample("git-guide.md"))
        let langs = a.codeBlocks.map { $0.declaredLanguage ?? CodeLanguage.detect($0.code) ?? "?" }
        #expect(langs == ["mermaid", "text", "python", "plantuml", "yaml", "latex", "mermaid", "bash"])
        #expect(a.codeBlocks[2].declaredLanguage == nil)
    }

    @Test func gitGuideFeatures() {
        let a = MarkdownAnalysis.analyze(Fixtures.sample("git-guide.md"))
        #expect(a.features.isSuperset(of: [.alerts, .issueLinks, .wikiLinks, .footnotes, .frontMatter]))
        #expect(MarkdownDialect.gfm.unrecognized(in: a.features).contains(.wikiLinks))
        #expect(!MarkdownDialect.gfm.unrecognized(in: a.features).contains(.alerts))
        #expect(MarkdownDialect.auto.unrecognized(in: a.features).isEmpty)
        #expect(MarkdownDialect.dialectsFound(in: a.features).contains(.obsidian))
    }

    @Test func handbookTableOfContents() {
        let a = MarkdownAnalysis.analyze(Fixtures.sample("api-handbook.md"))
        #expect(a.tableOfContents.count == 77)
        #expect(a.headings.filter { $0.level == 2 }.count == 12)
        #expect(Set(a.headings.map(\.slug)).count == a.headings.count)
    }

    @Test func uniqueSlugs() {
        var used = Set<String>()
        #expect(MarkdownAnalysis.slug("Install & Run!", used: &used) == "h-install-run")
        #expect(MarkdownAnalysis.slug("Install & Run", used: &used) == "h-install-run-2")
        #expect(MarkdownAnalysis.slug("!!!", used: &used) == "h-x")
    }

    @Test func wordsAndMinutes() {
        let a = MarkdownAnalysis.analyze("# Title\n\nOne two three `four` five.\n\n- six\n")
        #expect(a.wordCount == 7)
        #expect(a.readingMinutes == 1)
        #expect(MarkdownAnalysis.analyze(String(repeating: "word ", count: 900)).readingMinutes == 5)
    }

    @Test func featuresIgnoreCode() {
        #expect(MarkdownFeature.scan("```\n==not== ~~x~~\n```\n`[[a]]`").isEmpty)
        #expect(MarkdownFeature.scan("||spoiler|| and ==mark==") == [.spoilers, .highlight])
        #expect(MarkdownFeature.scan("| a | b |\n|---|---|") == [.tables])
        #expect(MarkdownFeature.scan("- [x] done") == [.taskLists])
    }
}

@Suite struct CodeLanguageTests {
    @Test func detectsCommonLanguages() {
        #expect(CodeLanguage.detect("SELECT id, name FROM users WHERE id = 1;") == "sql")
        #expect(CodeLanguage.detect("func greet(name: String) -> String {\n  return \"Hi \\(name)\"\n}") == "swift")
        #expect(CodeLanguage.detect("package main\n\nimport \"fmt\"\n\nfunc main() {\n  fmt.Println(\"hi\")\n}") == "go")
        #expect(CodeLanguage.detect("{\"a\": 1}") == "json")
        #expect(CodeLanguage.detect("<?xml version=\"1.0\"?><a/>") == "xml")
        #expect(CodeLanguage.detect("FROM swift:6.0\nRUN swift build") == "dockerfile")
        #expect(CodeLanguage.detect("hello world") == nil)
        #expect(CodeLanguage.detect("sequenceDiagram\n A->>B: hi") == "mermaid")
        #expect(CodeLanguage.detect("@startuml\nA -> B\n@enduml") == "plantuml")
    }

    @Test func normalizesAliases() {
        #expect(CodeLanguage.normalize("JS") == "javascript")
        #expect(CodeLanguage.normalize("sh") == "bash")
        #expect(CodeLanguage.normalize("html") == "xml")
        #expect(CodeLanguage.normalize("swift title=\"x\"") == "swift")
        #expect(CodeLanguage.displayName("cpp") == "C++")
    }
}

@Suite struct MarkdownLexerTests {
    @Test func highlightsLines() {
        let t = MarkdownLexer.tokens("---\na: b\n---\n# Head\n> quote `c`\n- [x] **bold** [l](http://x)\n```\ncode\n```")
        let kinds = t.map(\.kind)
        #expect(kinds.contains(.frontMatter))
        #expect(kinds.contains(.key))
        #expect(kinds.contains(.heading))
        #expect(kinds.contains(.quote))
        #expect(kinds.contains(.inlineCode))
        #expect(kinds.contains(.strong))
        #expect(kinds.contains(.url))
        #expect(kinds.contains(.codeFence))
        #expect(t.first { $0.kind == .heading }?.range == NSRange(location: 13, length: 6))
    }
}
