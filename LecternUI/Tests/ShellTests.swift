import Testing
import Foundation
@testable import LecternUI

@Suite struct UTF16LinesTests {
    @Test func lineStartsCountUTF16() {
        let l = UTF16Lines("ab\nсд😀\r\nx\ry")
        #expect(l.starts == [0, 3, 9, 11])
        #expect(l.length == 12)
        #expect(l.line(at: 0) == 0)
        #expect(l.line(at: 5) == 1)
        #expect(l.line(at: 10) == 2)
        #expect(l.line(at: 11) == 3)
        let ns = "ab\nсд😀\r\nx\ry" as NSString
        #expect(l.range(ofLine: 1, in: ns) == NSRange(location: 3, length: 4))
    }

    @Test func emptyText() {
        let l = UTF16Lines("")
        #expect(l.count == 1)
        #expect(l.line(at: 0) == 0)
    }
}

@Suite struct IssueMappingTests {
    @Test func issuesMapToTextRanges() {
        let text = "{\n  \"a\": 1\n  \"b\": 2\n}"
        let doc = JSONParser.parse(text, choice: .json)
        let marks = doc.issues.textIssues(for: text)
        #expect(marks.count == 1)
        #expect(marks[0].line == 1)
        #expect(marks[0].message == "Missing comma")
        let ns = text as NSString
        // The mark sits on the value before the missing comma.
        #expect(ns.substring(with: NSRange(location: marks[0].range.location, length: 1)) == "1")
    }

    @Test func everyIssueHasAMessage() {
        let kinds: [IssueKind] = [.missingComma, .unclosedTag("a"), .closingTagCaseMismatch(closing: "B", opening: "b"), .unquotedAttributeValue(name: "n", value: "1")]
        for k in kinds { #expect(k.localizedMessage == k.englishMessage) }
    }
}

@MainActor @Suite struct EditBufferTests {
    @Test func dirtyUndoAndSave() {
        let b = EditBuffer(text: "a")
        #expect(!b.isDirty)
        b.text = "ab"
        #expect(b.isDirty)
        b.replace(with: "abc")
        b.fixDescription = ["Added comma"]
        b.undo()
        #expect(b.text == "ab")
        b.undo()
        #expect(b.text == "a")
        #expect(!b.isDirty)
        #expect(b.fixDescription == nil)
        b.text = "z"
        b.markSaved()
        #expect(!b.isDirty)
        #expect(b.savedText == "z")
    }

    @Test func reloadKeepsUnsavedEdits() {
        let b = EditBuffer(text: "a")
        b.reload("b")
        #expect(b.text == "b")
        b.text = "edited"
        b.reload("c")
        #expect(b.text == "edited")
        #expect(b.savedText == "c")
    }

    @Test func versionChangesOnEdit() {
        let b = EditBuffer(text: "a")
        let v = b.version
        b.text = "a"
        #expect(b.version == v)
        b.text = "b"
        #expect(b.version == v + 1)
    }
}

@MainActor @Suite struct SaveCopyTests {
    @Test func copyNamesAreNumbered() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("orders.json")
        try Data("{}".utf8).write(to: original)
        var opened: [URL] = []
        let first = DocumentWriter.saveCopy("{\"a\":1}", original: original, defaultName: "x.json") { opened.append($0) }
        let second = DocumentWriter.saveCopy("{}", original: original, defaultName: "x.json") { opened.append($0) }
        #expect(first?.lastPathComponent == "orders (copy).json")
        #expect(second?.lastPathComponent == "orders (copy 2).json")
        #expect(opened.count == 2)
        #expect(try String(contentsOf: first!, encoding: .utf8) == "{\"a\":1}")
    }
}

@MainActor @Suite struct ControllerTests {
    private func make(_ text: String, family: DocumentFamily = .json) -> ReaderController<SourceFormat> {
        let shell = ShellState(family: family, fileURL: nil, text: text)
        return ReaderController(format: SourceFormat(shell: shell))
    }

    @Test func loadsIssuesAndTextMode() async {
        let c = make("{\"a\": 1 \"b\": 2}")
        await c.initialLoad()
        #expect(c.format.issues.count == 1)
        #expect(c.shell.contentMode == .text)
        #expect(c.commandState.isBroken)
        #expect(!c.commandState.isDirty)
    }

    @Test func searchCountsAndSteps() async {
        let c = make("{\"name\": \"lectern\", \"names\": [\"Lectern\"]}")
        await c.initialLoad()
        c.shell.query = "lectern"
        c.format.runSearch()
        #expect(c.shell.matchCount == 2)
        c.perform(.findNext)
        #expect(c.shell.matchIndex == 1)
        c.perform(.findNext)
        #expect(c.shell.matchIndex == 0)
        c.perform(.findPrevious)
        #expect(c.shell.matchIndex == 1)
        #expect(c.shell.reveal != nil)
    }

    @Test func editingAndRevert() async {
        let c = make("{}")
        await c.initialLoad()
        // An untitled document (no file URL) opens in the editor.
        #expect(c.shell.isEditing)
        c.perform(.toggleEdit)
        #expect(!c.shell.isEditing)
        c.perform(.toggleEdit)
        #expect(c.shell.isEditing)
        c.shell.buffer.text = "{\"x\": }"
        await c.reloadNow()
        #expect(c.format.issues.count == 1)
        #expect(c.editorSyntax.issues.count == 1)
        #expect(c.commandState.isDirty)
        c.perform(.revert)
        #expect(!c.shell.isDirty)
        c.perform(.finishEditing)
        #expect(!c.shell.isEditing)
    }

    @Test func zoomAndModes() async {
        let c = make("# Title", family: .markdown)
        await c.initialLoad()
        let size = c.shell.fontSize
        c.perform(.zoomIn)
        #expect(c.shell.fontSize == size + 1)
        c.perform(.zoomReset)
        #expect(c.shell.fontSize == Preferences.defaultFontSize)
        c.perform(.sidebarMode(.files))
        #expect(c.shell.sidebarMode == .files)
        c.perform(.toggleSidebar)
        #expect(c.shell.sidebarVisibility == .detailOnly)
        c.perform(.toggleInspector)
        #expect(!c.shell.inspectorShown) // not available for the source-only format
        c.perform(.contentMode(.structured))
        #expect(c.shell.contentMode != .structured)
    }
}
