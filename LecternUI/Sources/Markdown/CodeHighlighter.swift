import Foundation
import JavaScriptCore

/// Highlights code inside Markdown fences for the source view and the editor with the same
/// highlight.js build as the rendered view, run in JavaScriptCore. Results are cached per block.
@MainActor
public final class CodeHighlighter {
    public static let shared = CodeHighlighter()

    public struct Result: Sendable, Equatable {
        /// The language used ("text" when none).
        public var language: String
        /// Ranges relative to the block's code.
        public var tokens: [SyntaxToken]
    }

    private var context: JSContext?
    private var function: JSValue?
    private var scopes: [SyntaxKind] = []
    private var cache: [String: Result] = [:]
    private var loadFailed = false

    private init() {}

    private func load() -> Bool {
        if function != nil { return true }
        if loadFailed { return false }
        guard let url = LecternUIBundle.bundle.url(forResource: "highlight", withExtension: "js", subdirectory: "Web"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let ctx = JSContext() else {
            loadFailed = true
            return false
        }
        ctx.evaluateScript(source)
        guard let fn = ctx.objectForKeyedSubscript("lecternHighlight"), !fn.isUndefined,
              let names = ctx.objectForKeyedSubscript("lecternScopes")?.toArray() as? [String] else {
            loadFailed = true
            return false
        }
        context = ctx
        function = fn
        scopes = names.map(Self.kind(forScope:))
        return true
    }

    /// Highlights one block. `declared` is the fence info string, `override` a language picked by hand.
    public func highlight(_ code: String, declared: String, override: String? = nil) -> Result {
        let key = "\(declared)\u{1}\(override ?? "")\u{1}\(code)"
        if let hit = cache[key] { return hit }
        var result = Result(language: "text", tokens: [])
        if load(), let fn = function,
           let value = fn.call(withArguments: [code, declared, override ?? ""]) {
            result.language = value.objectForKeyedSubscript("lang")?.toString() ?? "text"
            if let flat = value.objectForKeyedSubscript("ranges")?.toArray() as? [NSNumber] {
                var tokens: [SyntaxToken] = []
                tokens.reserveCapacity(flat.count / 3)
                var i = 0
                while i + 2 < flat.count {
                    let s = flat[i + 2].intValue
                    if s >= 0, s < scopes.count, scopes[s] != .plain {
                        tokens.append(SyntaxToken(kind: scopes[s], range: NSRange(location: flat[i].intValue, length: flat[i + 1].intValue)))
                    }
                    i += 3
                }
                result.tokens = tokens
            }
        }
        if cache.count > 400 { cache.removeAll() }
        cache[key] = result
        return result
    }

    /// Markdown source tokens with the code inside fences highlighted by language.
    public func decorate(markdown text: String, overrides: [String: String] = [:]) -> [SyntaxToken] {
        let base = MarkdownLexer.tokens(text)
        let fences = MarkdownFences.scan(text)
        guard !fences.isEmpty else { return base }
        var out: [SyntaxToken] = []
        out.reserveCapacity(base.count)
        var f = 0
        for t in base {
            while f < fences.count, NSMaxRange(fences[f].contentRange) < t.range.location { f += 1 }
            if t.kind == .inlineCode, f < fences.count, NSLocationInRange(t.range.location, fences[f].contentRange) || (fences[f].contentRange.length == 0 && t.range.location == fences[f].contentRange.location) {
                continue
            }
            out.append(t)
        }
        for fence in fences where fence.contentRange.length > 0 {
            let r = highlight(fence.code, declared: fence.info, override: overrides[fence.key])
            if r.language == "mermaid" || r.language == "plantuml" { continue }
            for t in r.tokens {
                out.append(SyntaxToken(kind: t.kind, range: NSRange(location: fence.contentRange.location + t.range.location, length: t.range.length)))
            }
        }
        return out.sorted { $0.range.location < $1.range.location }
    }

    nonisolated static func kind(forScope s: String) -> SyntaxKind {
        switch s {
        case "keyword", "literal", "bullet", "name", "tag", "selector-tag", "doctag": .codeKeyword
        case "built_in", "symbol": .codeBuiltIn
        case "type": .codeType
        case "number": .number
        case "string", "regexp", "addition": .string
        case "comment", "quote", "deletion": .comment
        case "title", "section", "selector-class", "selector-id": .codeTitle
        case "attr", "attribute": .codeAttribute
        case "meta": .codeMeta
        case "variable", "property", "params", "template-variable": .codeVariable
        case "link": .url
        case "emphasis": .emphasis
        case "strong": .strong
        case "code": .inlineCode
        default: .plain
        }
    }
}
