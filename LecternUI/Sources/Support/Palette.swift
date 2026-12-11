import SwiftUI
import AppKit

/// Xcode-like colours from the mockups, as named colours in the framework's asset catalog.
public enum Palette {
    public static func color(_ name: String) -> Color { Color(name, bundle: LecternUIBundle.bundle) }
    public static func nsColor(_ name: String) -> NSColor { NSColor(named: name, bundle: LecternUIBundle.bundle) ?? .labelColor }

    public static var key: NSColor { nsColor("SyntaxKey") }
    public static var string: NSColor { nsColor("SyntaxString") }
    public static var number: NSColor { nsColor("SyntaxNumber") }
    public static var literal: NSColor { nsColor("SyntaxLiteral") }
    public static var comment: NSColor { nsColor("SyntaxComment") }
    public static var punctuation: NSColor { nsColor("SyntaxPunctuation") }
    public static var match: NSColor { nsColor("SearchMatch") }
    public static var current: NSColor { nsColor("SearchCurrent") }
    public static var errorText: NSColor { nsColor("ErrorText") }
    public static var errorLine: NSColor { nsColor("ErrorLine") }
    public static var lineNumber: NSColor { nsColor("LineNumber") }

    /// Foreground colour for a highlighting class.
    public static func foreground(_ kind: SyntaxKind) -> NSColor? {
        switch kind {
        case .key, .tagName: nsColor("SyntaxKey")
        case .string, .attributeValue, .inlineCode: nsColor("SyntaxString")
        case .number: nsColor("SyntaxNumber")
        case .literal, .attributeName, .entity, .listMarker, .html: nsColor("SyntaxLiteral")
        case .comment, .cdata, .declaration, .processingInstruction, .doctype, .frontMatter, .namespaceAttribute: nsColor("SyntaxComment")
        case .punctuation, .url, .codeFence: nsColor("SyntaxPunctuation")
        case .link, .quote: .controlAccentColor
        case .math: nsColor("SyntaxNumber")
        case .codeKeyword: nsColor("SyntaxLiteral")
        case .codeTitle: nsColor("SyntaxKey")
        case .codeType: nsColor("SyntaxCodeType")
        case .codeBuiltIn: nsColor("SyntaxCodeBuiltIn")
        case .codeAttribute: nsColor("SyntaxCodeAttribute")
        case .codeVariable: nsColor("SyntaxCodeVariable")
        case .codeMeta: nsColor("SyntaxCodeMeta")
        case .invalid: nsColor("ErrorText")
        case .heading, .strong, .emphasis, .plain: nil
        }
    }
}
