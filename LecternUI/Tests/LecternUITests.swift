import Testing
import UniformTypeIdentifiers
@testable import LecternUI

@Suite struct DocumentTypeTests {
    @Test func familiesReadTheirTypes() {
        #expect(JSONFileDocument.readableContentTypes.contains(.json))
        #expect(XMLFileDocument.readableContentTypes.contains(.propertyList))
        #expect(MarkdownFileDocument.readableContentTypes.contains(.lecternMarkdown))
    }

    @Test func newDocumentsAreParseable() {
        #expect(JSONParser.parse(String(decoding: JSONFileDocument().data, as: UTF8.self)).isParsed)
    }
}
