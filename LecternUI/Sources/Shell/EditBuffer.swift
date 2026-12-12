import SwiftUI
import AppKit

/// The text of a document while the user edits it. Changes stay here until Save;
/// Fix results are shown as unsaved edits too.
@Observable @MainActor
public final class EditBuffer {
    /// Text as saved on disk.
    public private(set) var savedText: String
    /// Current text (saved text plus unsaved edits).
    public var text: String {
        didSet { if text != oldValue { version += 1 } }
    }
    /// Increases on every change (to re-parse lazily).
    public private(set) var version = 0
    /// The text editor is open.
    public var isEditing = false
    /// The last change came from Fix (changes listed in the dirty capsule).
    public var fixDescription: [String]? = nil
    private var history: [String] = []
    @ObservationIgnored private var longestLineCache: (version: Int, bytes: Int)?

    /// Lines longer than this (in UTF-8 bytes) are not shown in the text editor: the system text engine lays out a
    /// line as a whole, and a minified file of a few megabytes would hang it.
    public static let longLineLimit = 100_000

    /// Length of the longest line, in UTF-8 bytes. Cached per version.
    public var longestLine: Int {
        if let c = longestLineCache, c.version == version { return c.bytes }
        let bytes = EditBuffer.longestLine(in: text)
        longestLineCache = (version, bytes)
        return bytes
    }

    /// The text has a line too long for the text editor.
    public var hasLongLines: Bool { longestLine > EditBuffer.longLineLimit }

    nonisolated static func longestLine(in text: String) -> Int {
        var text = text
        return text.withUTF8 { buf in
            guard let base = buf.baseAddress else { return 0 }
            var longest = 0
            var p = UnsafeRawPointer(base)
            let end = p + buf.count
            while p < end {
                let hit = memchr(p, 0x0A, end - p).map { UnsafeRawPointer($0) } ?? end
                longest = max(longest, hit - p)
                p = hit + 1
            }
            return longest
        }
    }

    public init(text: String) {
        self.savedText = text
        self.text = text
    }

    public var isDirty: Bool { text != savedText }

    /// Replaces the text as one undoable step (Fix, programmatic changes).
    public func replace(with new: String) {
        history.append(text)
        text = new
    }

    /// Undoes the last replace, or drops all edits.
    public func undo() {
        if let last = history.popLast() {
            text = last
        } else {
            text = savedText
        }
        if !isDirty { fixDescription = nil }
    }

    public func revert() {
        history.removeAll()
        text = savedText
        fixDescription = nil
    }

    /// Marks the current text as saved.
    public func markSaved() {
        savedText = text
        history.removeAll()
        fixDescription = nil
    }

    /// The document on disk changed (revert in Finder, another app): take the new text.
    public func reload(_ text: String) {
        guard text != savedText else { return }
        let hadEdits = isDirty
        savedText = text
        if !hadEdits { self.text = text }
    }
}

/// Writes text back through the DocumentGroup binding and asks AppKit to save it.
@MainActor
public struct DocumentWriter {
    let write: (Data) -> Void

    public init(write: @escaping (Data) -> Void) {
        self.write = write
    }

    public func save(_ text: String) {
        write(Data(text.utf8))
        // Let SwiftUI push the new value into the NSDocument, then save it.
        DispatchQueue.main.async {
            NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
        }
    }

    /// Writes `name (copy).ext` — or `name (fixed).ext` after Fix — next to the original (numbered when taken) and opens it.
    public static func saveCopy(_ text: String, original: URL?, defaultName: String, fixed: Bool = false, open: @escaping (URL) -> Void) -> URL? {
        let dir: URL
        let base: String
        let ext: String
        if let original {
            dir = original.deletingLastPathComponent()
            base = original.deletingPathExtension().lastPathComponent
            ext = original.pathExtension
        } else {
            dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            base = (defaultName as NSString).deletingPathExtension
            ext = (defaultName as NSString).pathExtension
        }
        let copyWord = fixed
            ? String(localized: "fixed", comment: "Suffix for a saved fixed copy: name (fixed).json")
            : String(localized: "copy", comment: "Suffix for a saved copy: name (copy).json")
        var n = 1
        var url: URL
        repeat {
            let suffix = n == 1 ? "(\(copyWord))" : "(\(copyWord) \(n))"
            url = dir.appendingPathComponent("\(base) \(suffix)").appendingPathExtension(ext)
            n += 1
        } while FileManager.default.fileExists(atPath: url.path)
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            open(url)
            return url
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }
}
