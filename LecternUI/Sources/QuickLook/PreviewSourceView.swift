import SwiftUI

/// Quick Look preview content: highlighted source with error marks (replaced by the readable views in Stage 7).
public struct PreviewSourceView: View {
    let text: String
    let syntax: SyntaxDecorations

    public init(data: Data, family: DocumentFamily) {
        let text = TextDecoding.load(data, xml: family == .xml).string
        self.text = text
        let bytes = Array(text.utf8)
        switch family {
        case .json:
            syntax = SyntaxDecorations(version: 1, tokens: JSONLexer.tokens(bytes: bytes), issues: JSONParser.parse(bytes: bytes).issues.textIssues(for: text))
        case .xml:
            syntax = SyntaxDecorations(version: 1, tokens: XMLLexer.tokens(bytes: bytes), issues: XMLSourceParser.parse(bytes: bytes).issues.textIssues(for: text))
        case .markdown:
            syntax = SyntaxDecorations(version: 1, tokens: MarkdownLexer.tokens(text))
        }
    }

    public var body: some View {
        SourceTextView(text: text, wraps: true, syntax: syntax)
    }
}
