import Foundation

/// Constructs that only some Markdown dialects understand.
public enum MarkdownFeature: String, Sendable, CaseIterable, Hashable, Codable {
    case alerts, issueLinks, wikiLinks, highlight, spoilers, strikethrough, tables, taskLists, footnotes, frontMatter

    /// Finds which dialect-specific constructs a document uses (outside fenced code).
    public static func scan(_ text: String) -> Set<MarkdownFeature> {
        var out = Set<MarkdownFeature>()
        var inFence = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = Substring(raw)
            let trimmed = line.drop(while: { $0 == " " })
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle(); continue }
            if inFence { continue }
            if trimmed.hasPrefix("> [!") || trimmed.hasPrefix(">[!") {
                let up = trimmed.uppercased()
                if ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"].contains(where: { up.contains("[!" + $0 + "]") }) { out.insert(.alerts) }
            }
            let isTableRow = trimmed.hasPrefix("|") && !trimmed.hasPrefix("||") && trimmed.dropFirst().contains("|")
            if isTableRow { out.insert(.tables) }
            if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [ ] ") || trimmed.hasPrefix("* [x] ") { out.insert(.taskLists) }
            if trimmed.hasPrefix("[^"), trimmed.contains("]:") { out.insert(.footnotes) }
            let s = String(line)
            // Inline code spans don't count.
            let noCode = removingCodeSpans(s)
            if noCode.contains("[[") && noCode.contains("]]") { out.insert(.wikiLinks) }
            if hasPair(noCode, "==") { out.insert(.highlight) }
            if hasPair(noCode, "||") && !isTableRow { out.insert(.spoilers) }
            if hasPair(noCode, "~~") { out.insert(.strikethrough) }
            if noCode.range(of: #"\[\^[^\]]+\]"#, options: .regularExpression) != nil { out.insert(.footnotes) }
            if noCode.range(of: #"\b[A-Z]{2,}-\d+\b"#, options: .regularExpression) != nil { out.insert(.issueLinks) }
        }
        return out
    }

    static func removingCodeSpans(_ s: String) -> String {
        guard s.contains("`") else { return s }
        return s.replacingOccurrences(of: #"`[^`]*`"#, with: "", options: .regularExpression)
    }

    static func hasPair(_ s: String, _ m: String) -> Bool {
        guard let a = s.range(of: m) else { return false }
        guard let b = s.range(of: m, range: a.upperBound..<s.endIndex) else { return false }
        return b.lowerBound > a.upperBound
    }
}

public enum MarkdownDialect: String, Sendable, CaseIterable, Codable {
    case auto, commonMark, gfm, gitLab, youTrack, obsidian, azureDevOps, docusaurus, pandoc, chat

    public var displayName: String {
        switch self {
        case .auto: "Auto"
        case .commonMark: "CommonMark"
        case .gfm: "GitHub (GFM)"
        case .gitLab: "GitLab"
        case .youTrack: "YouTrack"
        case .obsidian: "Obsidian"
        case .azureDevOps: "Azure DevOps Wiki"
        case .docusaurus: "Docusaurus / MkDocs"
        case .pandoc: "Pandoc"
        case .chat: "Discord / Telegram"
        }
    }

    /// Constructs this dialect renders (port of `SUP`).
    public var supported: Set<MarkdownFeature> {
        switch self {
        case .auto: Set(MarkdownFeature.allCases)
        case .commonMark: []
        case .gfm: [.alerts, .strikethrough, .tables, .taskLists, .footnotes, .frontMatter]
        case .gitLab: [.alerts, .strikethrough, .tables, .taskLists, .footnotes]
        case .youTrack: [.issueLinks, .strikethrough, .tables, .taskLists]
        case .obsidian: [.alerts, .wikiLinks, .highlight, .strikethrough, .tables, .taskLists, .footnotes, .frontMatter]
        case .azureDevOps: [.strikethrough, .tables, .taskLists, .frontMatter]
        case .docusaurus, .pandoc: [.strikethrough, .tables, .taskLists, .footnotes, .frontMatter]
        case .chat: [.spoilers, .strikethrough]
        }
    }

    /// Constructs used by the document that this dialect would leave as plain text.
    public func unrecognized(in used: Set<MarkdownFeature>) -> [MarkdownFeature] {
        MarkdownFeature.allCases.filter { used.contains($0) && !supported.contains($0) }
    }

    /// For Auto: the dialects whose own constructs were found in the document.
    public static func dialectsFound(in used: Set<MarkdownFeature>) -> [MarkdownDialect] {
        var out: [MarkdownDialect] = []
        if !used.isDisjoint(with: [.alerts, .taskLists, .tables, .footnotes, .strikethrough]) { out.append(.gfm) }
        if !used.isDisjoint(with: [.wikiLinks, .highlight]) { out.append(.obsidian) }
        if used.contains(.issueLinks) { out.append(.youTrack) }
        if used.contains(.spoilers) { out.append(.chat) }
        return out
    }
}
