import Foundation
import Markdown

public struct MarkdownHeading: Sendable, Hashable, Identifiable {
    public var level: Int
    public var title: String
    /// Anchor id assigned to the rendered heading (`h-…`, unique in the document).
    public var slug: String
    /// 1-based source line.
    public var line: Int
    public var id: String { slug }
}

public struct MarkdownCodeBlock: Sendable, Hashable {
    /// Language from the fence info string, lowercased; nil when there is none.
    public var declaredLanguage: String?
    public var code: String
    public var line: Int
}

/// Outline, statistics and code blocks of a Markdown file, computed with swift-markdown.
public struct MarkdownAnalysis: Sendable {
    public var headings: [MarkdownHeading]
    public var codeBlocks: [MarkdownCodeBlock]
    public var wordCount: Int
    /// Front matter (`---` block at the top), as key/value pairs in file order.
    public var frontMatter: [(key: String, value: String)]
    public var frontMatterLineCount: Int
    public var features: Set<MarkdownFeature>

    /// Minutes at 180 words per minute, at least 1.
    public var readingMinutes: Int { max(1, Int((Double(wordCount) / 180).rounded())) }

    /// Headings shown in the table of contents (levels 1–3).
    public var tableOfContents: [MarkdownHeading] { headings.filter { $0.level <= 3 } }

    public static func analyze(_ text: String) -> MarkdownAnalysis {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let (fm, fmLines, body) = splitFrontMatter(normalized)
        let document = Document(parsing: body)
        var walker = Walker(lineOffset: fmLines)
        walker.visit(document)
        var features = MarkdownFeature.scan(body)
        if !fm.isEmpty || fmLines > 0 { features.insert(.frontMatter) }
        let words = walker.plain.split(whereSeparator: { $0.isWhitespace }).count
        return MarkdownAnalysis(headings: walker.headings, codeBlocks: walker.code, wordCount: words, frontMatter: fm, frontMatterLineCount: fmLines, features: features)
    }

    /// Splits off a leading `---` … `---` block. Returns the pairs, the number of lines it took and the rest.
    static func splitFrontMatter(_ text: String) -> ([(key: String, value: String)], Int, String) {
        guard text.hasPrefix("---\n") else { return ([], 0, text) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var j = 1
        var items: [(key: String, value: String)] = []
        while j < lines.count, lines[j] != "---" {
            let l = lines[j]
            if let c = l.firstIndex(of: ":"), c != l.startIndex {
                items.append((String(l[..<c]).trimmingCharacters(in: .whitespaces), String(l[l.index(after: c)...]).trimmingCharacters(in: .whitespaces)))
            }
            j += 1
        }
        guard j < lines.count else { return ([], 0, text) }
        // Keep the line count by replacing front matter with empty lines.
        let rest = Array(repeating: "", count: j + 1).joined(separator: "\n") + "\n" + lines[(j + 1)...].joined(separator: "\n")
        return (items, j + 1, rest)
    }

    /// Anchor ids like the mockup's `slugOf`: `h-` + lowercased letters and digits joined by `-`, made unique.
    public static func slug(_ title: String, used: inout Set<String>) -> String {
        var out = ""
        var dash = false
        for ch in title.lowercased() {
            if ch.isLetter || ch.isNumber {
                if dash && !out.isEmpty { out.append("-") }
                out.append(ch)
                dash = false
            } else {
                dash = true
            }
        }
        let base = "h-" + (out.isEmpty ? "x" : out)
        var id = base
        var k = 2
        while used.contains(id) { id = base + "-\(k)"; k += 1 }
        used.insert(id)
        return id
    }

    struct Walker: MarkupWalker {
        let lineOffset: Int
        var headings: [MarkdownHeading] = []
        var code: [MarkdownCodeBlock] = []
        var plain = ""
        var used = Set<String>()

        init(lineOffset: Int) { self.lineOffset = lineOffset }

        mutating func visitHeading(_ heading: Heading) {
            let title = heading.plainText
            let line = (heading.range?.lowerBound.line ?? 1)
            headings.append(MarkdownHeading(level: heading.level, title: title, slug: MarkdownAnalysis.slug(title, used: &used), line: line))
            plain += title + "\n"
        }

        mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
            let lang = codeBlock.language?.trimmingCharacters(in: .whitespaces).lowercased()
            code.append(MarkdownCodeBlock(declaredLanguage: (lang?.isEmpty ?? true) ? nil : lang, code: codeBlock.code.hasSuffix("\n") ? String(codeBlock.code.dropLast()) : codeBlock.code, line: codeBlock.range?.lowerBound.line ?? 1))
            plain += codeBlock.code + "\n"
        }

        mutating func visitText(_ text: Text) { plain += text.string + " " }
        mutating func visitInlineCode(_ inlineCode: InlineCode) { plain += inlineCode.code + " " }
        mutating func visitSoftBreak(_ softBreak: SoftBreak) { plain += " " }
        mutating func visitLineBreak(_ lineBreak: LineBreak) { plain += "\n" }
        mutating func visitParagraph(_ paragraph: Paragraph) {
            descendInto(paragraph)
            plain += "\n"
        }
    }
}
