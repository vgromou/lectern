import Foundation

/// One parse error with its place in the file.
///
/// `kind` carries the meaning; the UI turns it into a localized message (see `IssueKind.englishMessage`
/// for the development-language text).
public struct ParseIssue: Sendable, Hashable, Identifiable {
    public var kind: IssueKind
    /// UTF-8 byte range in the source.
    public var byteRange: Range<Int>
    /// 1-based line.
    public var line: Int
    /// 1-based column in UTF-16 code units.
    public var column: Int
    /// Length in UTF-16 code units (at least 1).
    public var length: Int

    public var id: String { "\(byteRange.lowerBound):\(kind.code)" }

    public init(kind: IssueKind, byteRange: Range<Int>, line: Int, column: Int, length: Int) {
        self.kind = kind
        self.byteRange = byteRange
        self.line = line
        self.column = column
        self.length = max(1, length)
    }

    public var englishMessage: String { kind.englishMessage }
}

public enum IssueKind: Sendable, Hashable {
    // JSON
    case missingComma
    case extraComma
    case needsDoubleQuotes
    case unclosedString
    case unknownValue
    case commentsNotAllowed
    case extraBracket
    case expectedBracket(String)
    case missingValue
    case contentAfterEnd
    case extraColon
    case missingColon
    case unquotedKey
    case expectedKey
    case unclosedBracket(String)
    case lineBreakInString
    case invalidEscape(String)
    case unclosedComment
    case emptyDocument

    // XML
    case lessThanInText
    case ampersandWithoutEntity
    case invalidCharacterReference(String)
    case unknownEntity(String)
    case textOutsideRoot
    case cdataEndInText
    case unclosedXMLComment
    case doubleHyphenInComment
    case unclosedCDATA
    case cdataOutsideRoot
    case unknownMarkup
    case doctypeAfterRoot
    case unclosedMarkup
    case unclosedProcessingInstruction
    case processingInstructionWithoutName
    case xmlDeclarationNotAtStart
    case expectedGreaterThan(String)
    case closingTagWithoutName
    case unclosedTag(String)
    case closingTagCaseMismatch(closing: String, opening: String)
    case extraClosingTag(String)
    case truncatedTag(String)
    case unexpectedCharacterInTag(String)
    case missingSpaceBetweenAttributes
    case unclosedAttributeValue
    case unquotedAttributeValue(name: String, value: String)
    case missingValueAfterEquals
    case attributeWithoutValue(String)
    case duplicateAttribute(String)
    case secondRoot(String)
    case noRootElement
    case undeclaredPrefix(String)

    // YAML
    case yamlBadIndentation
    case yamlTabIndentation
    case yamlUnexpectedContent
    case yamlKeyNotAllowed
    case yamlListNotAllowed
    case yamlComplexKey
    case yamlMultilineKey
    case yamlReservedIndicator(String)
    case yamlBlockScalarHeader
    case yamlUnknownAlias(String)
    case yamlTooDeep

    /// Stable code, used in ids and golden files.
    public var code: String {
        switch self {
        case .missingComma: "missingComma"
        case .extraComma: "extraComma"
        case .needsDoubleQuotes: "needsDoubleQuotes"
        case .unclosedString: "unclosedString"
        case .unknownValue: "unknownValue"
        case .commentsNotAllowed: "commentsNotAllowed"
        case .extraBracket: "extraBracket"
        case .expectedBracket: "expectedBracket"
        case .missingValue: "missingValue"
        case .contentAfterEnd: "contentAfterEnd"
        case .extraColon: "extraColon"
        case .missingColon: "missingColon"
        case .unquotedKey: "unquotedKey"
        case .expectedKey: "expectedKey"
        case .unclosedBracket: "unclosedBracket"
        case .lineBreakInString: "lineBreakInString"
        case .invalidEscape: "invalidEscape"
        case .unclosedComment: "unclosedComment"
        case .emptyDocument: "emptyDocument"
        case .lessThanInText: "lessThanInText"
        case .ampersandWithoutEntity: "ampersandWithoutEntity"
        case .invalidCharacterReference: "invalidCharacterReference"
        case .unknownEntity: "unknownEntity"
        case .textOutsideRoot: "textOutsideRoot"
        case .cdataEndInText: "cdataEndInText"
        case .unclosedXMLComment: "unclosedXMLComment"
        case .doubleHyphenInComment: "doubleHyphenInComment"
        case .unclosedCDATA: "unclosedCDATA"
        case .cdataOutsideRoot: "cdataOutsideRoot"
        case .unknownMarkup: "unknownMarkup"
        case .doctypeAfterRoot: "doctypeAfterRoot"
        case .unclosedMarkup: "unclosedMarkup"
        case .unclosedProcessingInstruction: "unclosedProcessingInstruction"
        case .processingInstructionWithoutName: "processingInstructionWithoutName"
        case .xmlDeclarationNotAtStart: "xmlDeclarationNotAtStart"
        case .expectedGreaterThan: "expectedGreaterThan"
        case .closingTagWithoutName: "closingTagWithoutName"
        case .unclosedTag: "unclosedTag"
        case .closingTagCaseMismatch: "closingTagCaseMismatch"
        case .extraClosingTag: "extraClosingTag"
        case .truncatedTag: "truncatedTag"
        case .unexpectedCharacterInTag: "unexpectedCharacterInTag"
        case .missingSpaceBetweenAttributes: "missingSpaceBetweenAttributes"
        case .unclosedAttributeValue: "unclosedAttributeValue"
        case .unquotedAttributeValue: "unquotedAttributeValue"
        case .missingValueAfterEquals: "missingValueAfterEquals"
        case .attributeWithoutValue: "attributeWithoutValue"
        case .duplicateAttribute: "duplicateAttribute"
        case .secondRoot: "secondRoot"
        case .noRootElement: "noRootElement"
        case .undeclaredPrefix: "undeclaredPrefix"
        case .yamlBadIndentation: "yamlBadIndentation"
        case .yamlTabIndentation: "yamlTabIndentation"
        case .yamlUnexpectedContent: "yamlUnexpectedContent"
        case .yamlKeyNotAllowed: "yamlKeyNotAllowed"
        case .yamlListNotAllowed: "yamlListNotAllowed"
        case .yamlComplexKey: "yamlComplexKey"
        case .yamlMultilineKey: "yamlMultilineKey"
        case .yamlReservedIndicator: "yamlReservedIndicator"
        case .yamlBlockScalarHeader: "yamlBlockScalarHeader"
        case .yamlUnknownAlias: "yamlUnknownAlias"
        case .yamlTooDeep: "yamlTooDeep"
        }
    }

    /// Development-language (English) message. The UI localizes the same texts through its String Catalog.
    public var englishMessage: String {
        switch self {
        case .missingComma: "Missing comma"
        case .extraComma: "Extra comma"
        case .needsDoubleQuotes: "Use double quotes"
        case .unclosedString: "Unclosed string"
        case .unknownValue: "Unknown value"
        case .commentsNotAllowed: "Comments aren’t allowed in JSON"
        case .extraBracket: "Extra bracket"
        case .expectedBracket(let b): "Expected “\(b)”"
        case .missingValue: "Missing value"
        case .contentAfterEnd: "Extra content after the end of the document"
        case .extraColon: "Extra colon"
        case .missingColon: "Missing colon"
        case .unquotedKey: "Key without quotes"
        case .expectedKey: "Expected a key"
        case .unclosedBracket(let b): "Bracket “\(b)” isn’t closed"
        case .lineBreakInString: "Line break inside a string; use \\n"
        case .invalidEscape(let e): "Invalid escape sequence \(e)"
        case .unclosedComment: "Unclosed comment"
        case .emptyDocument: "The file is empty"
        case .lessThanInText: "“<” in text: replace it with &lt;"
        case .ampersandWithoutEntity: "“&” without an entity: replace it with &amp;"
        case .invalidCharacterReference(let r): "Invalid character reference \(r)"
        case .unknownEntity(let e): "Unknown entity \(e)"
        case .textOutsideRoot: "Text outside the root element"
        case .cdataEndInText: "“]]>” isn’t allowed in text"
        case .unclosedXMLComment: "Unclosed comment: missing “-->”"
        case .doubleHyphenInComment: "“--” isn’t allowed inside a comment"
        case .unclosedCDATA: "Unclosed CDATA section: missing “]]>”"
        case .cdataOutsideRoot: "CDATA outside the root element"
        case .unknownMarkup: "Unknown “<!” construct"
        case .doctypeAfterRoot: "DOCTYPE must come before the root element"
        case .unclosedMarkup: "Unclosed “<!” construct"
        case .unclosedProcessingInstruction: "Unclosed processing instruction: missing “?>”"
        case .processingInstructionWithoutName: "A name is required after “<?”"
        case .xmlDeclarationNotAtStart: "The <?xml …?> declaration must be at the very start of the file"
        case .expectedGreaterThan(let n): "Expected “>” after </\(n)"
        case .closingTagWithoutName: "A tag name is required after “</”"
        case .unclosedTag(let n): "Tag <\(n)> isn’t closed"
        case .closingTagCaseMismatch(let c, let o): "Closing </\(c)> doesn’t match <\(o)>: case matters"
        case .extraClosingTag(let n): "Extra closing tag </\(n)>"
        case .truncatedTag(let n): "Tag <\(n)> is cut off: missing “>”"
        case .unexpectedCharacterInTag(let c): "Unexpected character “\(c)” in tag"
        case .missingSpaceBetweenAttributes: "Attributes need a space between them"
        case .unclosedAttributeValue: "Attribute value isn’t closed with a quote"
        case .unquotedAttributeValue(let n, let v): "Attribute value without quotes: \(n)=\"\(v)\""
        case .missingValueAfterEquals: "Missing value after “=”"
        case .attributeWithoutValue(let n): "Attribute “\(n)” has no value"
        case .duplicateAttribute(let n): "Duplicate attribute “\(n)”"
        case .secondRoot(let n): "Second root element <\(n)>: XML allows only one"
        case .noRootElement: "No root element"
        case .undeclaredPrefix(let p): "Prefix “\(p)” isn’t declared"
        case .yamlBadIndentation: "Wrong indentation"
        case .yamlTabIndentation: "Tabs aren’t allowed in indentation: use spaces"
        case .yamlUnexpectedContent: "Unexpected text after the value"
        case .yamlKeyNotAllowed: "A key can’t start here: put the value on its own line or quote it"
        case .yamlListNotAllowed: "A list item can’t start here"
        case .yamlComplexKey: "A list or mapping as a key isn’t supported"
        case .yamlMultilineKey: "A key must fit on one line"
        case .yamlReservedIndicator(let c): "“\(c)” can’t start a value: quote it"
        case .yamlBlockScalarHeader: "Invalid block scalar header"
        case .yamlUnknownAlias(let a): "Unknown alias *\(a)"
        case .yamlTooDeep: "Nesting is too deep"
        }
    }
}

/// Builds `ParseIssue` values from byte offsets.
struct IssueBuilder {
    let bytes: [UInt8]
    let lines: LineIndex
    var issues: [ParseIssue] = []

    init(bytes: [UInt8], lines: LineIndex) {
        self.bytes = bytes
        self.lines = lines
    }

    mutating func add(_ kind: IssueKind, at offset: Int, byteLength: Int = 1) {
        let start = max(0, min(offset, bytes.count))
        let end = max(start, min(start + max(1, byteLength), bytes.count))
        let loc = lines.location(ofByte: start, in: bytes)
        let len = LineIndex.utf16Length(bytes, start, end)
        issues.append(ParseIssue(kind: kind, byteRange: start..<max(end, start + 1), line: loc.line, column: loc.column, length: max(1, len)))
    }
}
