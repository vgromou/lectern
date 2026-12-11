import SwiftUI

/// A format that shows only the highlighted source text with error marks.
/// Used by the apps until a richer format exists for a file, and as the fallback view.
@Observable @MainActor
public final class SourceFormat: ReaderFormat {
    public let shell: ShellState
    public private(set) var issues: [ParseIssue] = []
    private(set) var text = ""
    private(set) var syntax = SyntaxDecorations()
    private(set) var matches: [NSRange] = []
    private var version = 0

    public init(shell: ShellState) {
        self.shell = shell
    }

    public func reload(_ text: String) async {
        let family = shell.family
        let start = Date()
        let result = await Task.detached(priority: .userInitiated) { () -> ([SyntaxToken], [ParseIssue]) in
            let bytes = Array(text.utf8)
            switch family {
            case .json:
                return (JSONLexer.tokens(bytes: bytes), JSONParser.parse(bytes: bytes).issues)
            case .xml:
                return (XMLLexer.tokens(bytes: bytes), XMLSourceParser.parse(bytes: bytes).issues)
            case .markdown:
                return (MarkdownLexer.tokens(text), [])
            }
        }.value
        shell.parseSeconds = Date().timeIntervalSince(start)
        self.text = text
        issues = result.1
        version += 1
        syntax = SyntaxDecorations(version: version, tokens: result.0, issues: result.1.textIssues(for: text))
    }

    public var structuredAvailable: Bool { false }
    public var canFix: Bool { false }
    public var fixCount: Int { 0 }
    public var statsText: String {
        let lines = UTF16Lines(text).count
        return String(localized: "\(lines) lines")
    }
    public var supportsFolding: Bool { false }
    public var inspectorAvailable: Bool { false }
    public var outlineTitle: String { String(localized: "Structure") }
    public var searchPrompt: String { String(localized: "Search") }
    public var copyPrimaryTitle: String { String(localized: "Copy Text") }

    public func copyPrimary() { shell.copy(shell.buffer.text) }

    public func copyMenuItems() -> [CopyMenuItem] {
        [CopyMenuItem(String(localized: "Copy Text")) { [weak self] in self?.copyPrimary() }]
    }

    public func editorDecorations(for text: String, version: Int) -> SyntaxDecorations {
        let tokens: [SyntaxToken]
        switch shell.family {
        case .json: tokens = JSONLexer.tokens(text)
        case .xml: tokens = XMLLexer.tokens(text)
        case .markdown: tokens = MarkdownLexer.tokens(text)
        }
        return SyntaxDecorations(version: version, tokens: tokens, issues: issues.textIssues(for: text))
    }

    public func runSearch() {
        matches = shell.hasQuery ? SearchEngine.ranges(of: shell.query, in: text) : []
        shell.matchCount = matches.count
        shell.matchIndex = min(shell.matchIndex, max(0, matches.count - 1))
        revealMatch()
    }

    public func stepMatch(_ delta: Int) {
        guard !matches.isEmpty else { return }
        shell.matchIndex = (shell.matchIndex + delta + matches.count) % matches.count
        revealMatch()
    }

    private func revealMatch() {
        guard shell.matchIndex < matches.count else { return }
        let m = matches[shell.matchIndex]
        shell.requestReveal(utf16: m.location, length: m.length)
    }

    public func submitSearch() -> Bool { false }
    public func perform(_ command: ReaderCommand) -> Bool { false }
    public func fill(_ state: inout CommandState) {
        state.rawTextAvailable = false
    }

    public func structuredView() -> some View { EmptyView() }

    public func textView() -> some View {
        SourceTextView(
            text: text, wraps: shell.family == .markdown, fontSize: shell.fontSize, syntax: syntax,
            search: SearchDecorations(matches: matches, current: matches.isEmpty ? nil : shell.matchIndex),
            reveal: shell.reveal)
    }

    public func outlineView() -> some View {
        List {
            Section(outlineTitle) {
                ForEach(Array(issues.prefix(200).enumerated()), id: \.offset) { i, issue in
                    Button(String(localized: "Line \(issue.line): \(issue.localizedMessage)")) {
                        self.shell.issueIndex = i
                        let mark = issue.textIssue(lines: UTF16Lines(self.text))
                        self.shell.requestReveal(utf16: mark.range.location, length: mark.range.length)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
    }

    public func resultsView() -> some View {
        let lines = UTF16Lines(text)
        let ns = text as NSString
        return List {
            Section(String(localized: "Search Results")) {
                ForEach(Array(matches.prefix(500).enumerated()), id: \.offset) { i, m in
                    let line = lines.line(at: m.location)
                    Button {
                        self.shell.matchIndex = i
                        self.revealMatch()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "Line \(line + 1)")).font(.caption).foregroundStyle(.secondary)
                            Text(ns.substring(with: lines.range(ofLine: line, in: ns)).trimmingCharacters(in: .whitespaces))
                                .lineLimit(1)
                                .font(.callout.monospaced())
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
    }

    public func inspectorView() -> some View { EmptyView() }
    public func statusView() -> some View { EmptyView() }
}
