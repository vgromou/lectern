import Foundation
import LecternKit

nonisolated extension IssueKind {
    /// The error message in the user's language (String Catalog of the app).
    public var localizedMessage: String {
        switch self {
        case .missingComma: String(localized: "Missing comma", comment: "Parse error")
        case .extraComma: String(localized: "Extra comma", comment: "Parse error")
        case .needsDoubleQuotes: String(localized: "Use double quotes", comment: "Parse error")
        case .unclosedString: String(localized: "Unclosed string", comment: "Parse error")
        case .unknownValue: String(localized: "Unknown value", comment: "Parse error")
        case .commentsNotAllowed: String(localized: "Comments aren’t allowed in JSON", comment: "Parse error")
        case .extraBracket: String(localized: "Extra bracket", comment: "Parse error")
        case .expectedBracket(let b): String(localized: "Expected “\(b)”", comment: "Parse error")
        case .missingValue: String(localized: "Missing value", comment: "Parse error")
        case .contentAfterEnd: String(localized: "Extra content after the end of the document", comment: "Parse error")
        case .extraColon: String(localized: "Extra colon", comment: "Parse error")
        case .missingColon: String(localized: "Missing colon", comment: "Parse error")
        case .unquotedKey: String(localized: "Key without quotes", comment: "Parse error")
        case .expectedKey: String(localized: "Expected a key", comment: "Parse error")
        case .unclosedBracket(let b): String(localized: "Bracket “\(b)” isn’t closed", comment: "Parse error")
        case .lineBreakInString: String(localized: "Line break inside a string; use \\n", comment: "Parse error")
        case .invalidEscape(let e): String(localized: "Invalid escape sequence \(e)", comment: "Parse error")
        case .unclosedComment: String(localized: "Unclosed comment", comment: "Parse error")
        case .emptyDocument: String(localized: "The file is empty", comment: "Parse error")
        case .lessThanInText: String(localized: "“<” in text: replace it with &lt;", comment: "Parse error")
        case .ampersandWithoutEntity: String(localized: "“&” without an entity: replace it with &amp;", comment: "Parse error")
        case .invalidCharacterReference(let r): String(localized: "Invalid character reference \(r)", comment: "Parse error")
        case .unknownEntity(let e): String(localized: "Unknown entity \(e)", comment: "Parse error")
        case .textOutsideRoot: String(localized: "Text outside the root element", comment: "Parse error")
        case .cdataEndInText: String(localized: "“]]>” isn’t allowed in text", comment: "Parse error")
        case .unclosedXMLComment: String(localized: "Unclosed comment: missing “-->”", comment: "Parse error")
        case .doubleHyphenInComment: String(localized: "“--” isn’t allowed inside a comment", comment: "Parse error")
        case .unclosedCDATA: String(localized: "Unclosed CDATA section: missing “]]>”", comment: "Parse error")
        case .cdataOutsideRoot: String(localized: "CDATA outside the root element", comment: "Parse error")
        case .unknownMarkup: String(localized: "Unknown “<!” construct", comment: "Parse error")
        case .doctypeAfterRoot: String(localized: "DOCTYPE must come before the root element", comment: "Parse error")
        case .unclosedMarkup: String(localized: "Unclosed “<!” construct", comment: "Parse error")
        case .unclosedProcessingInstruction: String(localized: "Unclosed processing instruction: missing “?>”", comment: "Parse error")
        case .processingInstructionWithoutName: String(localized: "A name is required after “<?”", comment: "Parse error")
        case .xmlDeclarationNotAtStart: String(localized: "The <?xml …?> declaration must be at the very start of the file", comment: "Parse error")
        case .expectedGreaterThan(let n): String(localized: "Expected “>” after </\(n)", comment: "Parse error")
        case .closingTagWithoutName: String(localized: "A tag name is required after “</”", comment: "Parse error")
        case .unclosedTag(let n): String(localized: "Tag <\(n)> isn’t closed", comment: "Parse error")
        case .closingTagCaseMismatch(let c, let o): String(localized: "Closing </\(c)> doesn’t match <\(o)>: case matters", comment: "Parse error")
        case .extraClosingTag(let n): String(localized: "Extra closing tag </\(n)>", comment: "Parse error")
        case .truncatedTag(let n): String(localized: "Tag <\(n)> is cut off: missing “>”", comment: "Parse error")
        case .unexpectedCharacterInTag(let c): String(localized: "Unexpected character “\(c)” in tag", comment: "Parse error")
        case .missingSpaceBetweenAttributes: String(localized: "Attributes need a space between them", comment: "Parse error")
        case .unclosedAttributeValue: String(localized: "Attribute value isn’t closed with a quote", comment: "Parse error")
        case .unquotedAttributeValue(let n, let v): String(localized: "Attribute value without quotes: \(n)=\"\(v)\"", comment: "Parse error")
        case .missingValueAfterEquals: String(localized: "Missing value after “=”", comment: "Parse error")
        case .attributeWithoutValue(let n): String(localized: "Attribute “\(n)” has no value", comment: "Parse error")
        case .duplicateAttribute(let n): String(localized: "Duplicate attribute “\(n)”", comment: "Parse error")
        case .secondRoot(let n): String(localized: "Second root element <\(n)>: XML allows only one", comment: "Parse error")
        case .noRootElement: String(localized: "No root element", comment: "Parse error")
        case .undeclaredPrefix(let p): String(localized: "Prefix “\(p)” isn’t declared", comment: "Parse error")
        case .yamlBadIndentation: String(localized: "Wrong indentation", comment: "Parse error")
        case .yamlTabIndentation: String(localized: "Tabs aren’t allowed in indentation: use spaces", comment: "Parse error")
        case .yamlUnexpectedContent: String(localized: "Unexpected text after the value", comment: "Parse error")
        case .yamlKeyNotAllowed: String(localized: "A key can’t start here: put the value on its own line or quote it", comment: "Parse error")
        case .yamlListNotAllowed: String(localized: "A list item can’t start here", comment: "Parse error")
        case .yamlComplexKey: String(localized: "A list or mapping as a key isn’t supported", comment: "Parse error")
        case .yamlMultilineKey: String(localized: "A key must fit on one line", comment: "Parse error")
        case .yamlReservedIndicator(let c): String(localized: "“\(c)” can’t start a value: quote it", comment: "Parse error")
        case .yamlBlockScalarHeader: String(localized: "Invalid block scalar header", comment: "Parse error")
        case .yamlUnknownAlias(let a): String(localized: "Unknown alias *\(a)", comment: "Parse error")
        case .yamlTooDeep: String(localized: "Nesting is too deep", comment: "Parse error")
        }
    }
}

nonisolated extension ParseIssue {
    public var localizedMessage: String { kind.localizedMessage }

    /// The issue as a mark in a text view showing the same text.
    public func textIssue(lines: UTF16Lines) -> TextIssue {
        let line = max(0, line - 1)
        let start = line < lines.starts.count ? lines.starts[line] : lines.length
        let loc = min(lines.length, start + max(0, column - 1))
        return TextIssue(line: line, range: NSRange(location: loc, length: length), message: localizedMessage)
    }
}

nonisolated extension Array where Element == ParseIssue {
    public func textIssues(for text: String) -> [TextIssue] {
        let lines = UTF16Lines(text)
        return map { $0.textIssue(lines: lines) }
    }
}
