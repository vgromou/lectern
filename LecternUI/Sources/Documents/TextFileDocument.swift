import SwiftUI
import UniformTypeIdentifiers

nonisolated public extension UTType {
    /// JSON with comments (`.jsonc`), declared by Lectern JSON.
    static let lecternJSONC = UTType(exportedAs: "app.lectern.jsonc", conformingTo: .plainText)
    /// JSON Lines (`.jsonl`, `.ndjson`), declared by Lectern JSON.
    static let lecternJSONLines = UTType(exportedAs: "app.lectern.json-lines", conformingTo: .plainText)
    /// Atom feeds, declared by Lectern XML.
    static let lecternAtom = UTType(exportedAs: "app.lectern.atom", conformingTo: .xml)
    /// RSS feeds.
    static let lecternRSS = UTType(importedAs: "public.rss", conformingTo: .xml)
    /// Markdown.
    static let lecternMarkdown = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
}

/// The three document families.
nonisolated public enum DocumentFamily: String, Sendable, CaseIterable {
    case markdown, json, xml

    public var readableTypes: [UTType] {
        switch self {
        case .markdown: [.lecternMarkdown, .plainText]
        case .json: [.json, .lecternJSONC, .lecternJSONLines, .yaml]
        case .xml: [.xml, .propertyList, .lecternRSS, .lecternAtom, .svg]
        }
    }

    public var newFileType: UTType {
        switch self {
        case .markdown: .lecternMarkdown
        case .json: .json
        case .xml: .xml
        }
    }
}

/// A document kept as the bytes from disk. Parsing happens in the view model, off the main thread.
nonisolated public protocol LecternFileDocument: FileDocument, Sendable {
    static var family: DocumentFamily { get }
    var data: Data { get set }
    init(data: Data)
}

nonisolated public extension LecternFileDocument {
    static var readableContentTypes: [UTType] { family.readableTypes }
    static var writableContentTypes: [UTType] { family.readableTypes }

    init(configuration: ReadConfiguration) throws {
        guard let d = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.init(data: d)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    var text: String { String(decoding: data, as: UTF8.self) }
}

nonisolated public struct MarkdownFileDocument: LecternFileDocument {
    public static let family = DocumentFamily.markdown
    public var data: Data
    public init(data: Data = Data()) { self.data = data }
}

nonisolated public struct JSONFileDocument: LecternFileDocument {
    public static let family = DocumentFamily.json
    public var data: Data
    public init(data: Data = Data("{\n  \n}\n".utf8)) { self.data = data }
}

nonisolated public struct XMLFileDocument: LecternFileDocument {
    public static let family = DocumentFamily.xml
    public var data: Data
    public init(data: Data = Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<root/>\n".utf8)) { self.data = data }
}
