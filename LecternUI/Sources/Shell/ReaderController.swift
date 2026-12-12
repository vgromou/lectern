import SwiftUI
import AppKit
import os

let perfLog = Logger(subsystem: "app.lectern", category: "performance")

/// Phase timings on stderr when LECTERN_PERF is set (used to measure opening large files).
func perfMark(_ what: String, since: TimeInterval) {
    guard ProcessInfo.processInfo.environment["LECTERN_PERF"] != nil else { return }
    let ms = Int((ProcessInfo.processInfo.systemUptime - since) * 1000)
    FileHandle.standardError.write(Data("  \(what): \(ms) ms\n".utf8))
}

/// Owns a window's format model and shell state, runs re-parsing, and answers menu commands.
@Observable @MainActor
public final class ReaderController<F: ReaderFormat>: ReaderCommandTarget {
    public let format: F
    public var shell: ShellState { format.shell }
    /// Highlighting for the editor (only while editing).
    public private(set) var editorSyntax = SyntaxDecorations()
    public private(set) var isLoading = true

    @ObservationIgnored var write: ((Data) -> Void)?
    @ObservationIgnored var openURL: ((URL) -> Void)?
    /// Opens a document and returns once its window is up.
    @ObservationIgnored var openURLAndWait: ((URL) async -> Void)?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var loadedVersion = -1

    public init(format: F) {
        self.format = format
    }

    // MARK: Loading

    /// After the content view is swapped, keyboard focus must not stay in the view that was hidden.
    func releaseHiddenFocus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            for window in NSApp.windows {
                guard let responder = window.firstResponder as? NSView else { continue }
                var v: NSView? = responder
                while let view = v {
                    if view.isHidden || view.alphaValue < 0.01 {
                        window.makeFirstResponder(nil)
                        break
                    }
                    v = view.superview
                }
            }
        }
    }

    func initialLoad() async {
        perfMark("load start", since: shell.createdAt)
        await reloadNow()
        perfMark("reload done", since: shell.createdAt)
        isLoading = false
        shell.contentMode = FileMemory.value(shell.fileURL, "view", default: shell.contentMode)
        if !format.structuredAvailable { shell.contentMode = .text }
        if let dir = ProcessInfo.processInfo.environment["LECTERN_SNAPSHOT"], let name = shell.fileURL?.lastPathComponent {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.5))
                WindowSnapshot.write(named: name, to: dir)
            }
        }
        let created = shell.createdAt
        let bytes = shell.buffer.text.utf8.count
        let parse = shell.parseSeconds
        DispatchQueue.main.async {
            let ms = Int((ProcessInfo.processInfo.systemUptime - created) * 1000)
            perfLog.log("first paint \(ms, privacy: .public) ms for \(bytes, privacy: .public) bytes (parse \(Int(parse * 1000), privacy: .public) ms)")
            if ProcessInfo.processInfo.environment["LECTERN_PERF"] != nil {
                FileHandle.standardError.write(Data("first paint \(ms) ms for \(bytes) bytes (parse \(Int(parse * 1000)) ms)\n".utf8))
            }
        }
        // A new, untitled document opens ready for typing.
        if shell.fileURL == nil && !shell.isEditing && !shell.buffer.hasLongLines { setEditing(true) }
        let files = await FolderFiles.list(near: shell.fileURL, family: shell.family)
        shell.folderFiles = files
    }

    func reloadNow() async {
        let version = shell.buffer.version
        let text = shell.buffer.text
        await format.reload(text)
        loadedVersion = version
        if shell.isEditing { editorSyntax = format.editorDecorations(for: text, version: version) }
        shell.issueIndex = min(shell.issueIndex, max(0, format.issues.count - 1))
        if shell.hasQuery { format.runSearch() }
    }

    /// Text changed: parse again after a short pause.
    func textChanged() {
        reloadTask?.cancel()
        reloadTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(shell.isEditing ? 220 : 0))
            guard !Task.isCancelled else { return }
            await reloadNow()
        }
    }

    func queryChanged() {
        searchTask?.cancel()
        searchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            shell.matchIndex = 0
            format.runSearch()
        }
    }

    // MARK: Editing

    public func setEditing(_ on: Bool) {
        guard on != shell.isEditing else { return }
        if on, shell.buffer.hasLongLines {
            offerFormatting()
            return
        }
        if on {
            editorSyntax = format.editorDecorations(for: shell.buffer.text, version: shell.buffer.version)
        }
        withAnimation(.snappy) { shell.buffer.isEditing = on }
        if !on, format.structuredAvailable, shell.contentMode == .text, FileMemory.string(shell.fileURL, "view") == nil {
            shell.contentMode = .structured
        }
    }

    /// The file has a line too long for the editor (a minified file): offer to edit it formatted instead.
    private func offerFormatting() {
        let size = ByteCountFormatter.string(fromByteCount: Int64(shell.buffer.longestLine), countStyle: .file)
        let alert = NSAlert()
        alert.messageText = String(localized: "This file has a line too long to edit")
        // Formatting takes about a second per 100 MB, so a huge file is not offered it; nor is one whose values
        // alone are too long (long strings stay on one line).
        let formatted = shell.buffer.text.utf8.count > 50_000_000 ? nil : format.formattedForEditing()
            .flatMap { EditBuffer.longestLine(in: $0) <= EditBuffer.longLineLimit ? $0 : nil }
        if formatted != nil {
            alert.informativeText = String(localized: "The longest line is \(size). Format the file to edit it: each value goes on its own line. The file changes only when you save it.")
            alert.addButton(withTitle: String(localized: "Format and Edit"))
            alert.addButton(withTitle: String(localized: "Cancel"))
        } else {
            alert.informativeText = String(localized: "The longest line is \(size). Lectern edits lines up to 100 KB long.")
            alert.addButton(withTitle: String(localized: "OK"))
        }
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertFirstButtonReturn, let formatted else { return }
            shell.buffer.replace(with: formatted)
            shell.buffer.fixDescription = [String(localized: "Formatted: each value on its own line")]
            setEditing(true)
        }
        guard let window = shell.window else { NSSound.beep(); return }
        alert.beginSheetModal(for: window, completionHandler: apply)
    }

    public func save() {
        guard shell.isDirty, let write else { return }
        write(Data(shell.buffer.text.utf8))
        shell.buffer.markSaved()
        DispatchQueue.main.async {
            NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
        }
    }

    public func saveCopy() {
        let url = DocumentWriter.saveCopy(shell.buffer.text, original: shell.fileURL, defaultName: shell.fileName, fixed: shell.buffer.fixDescription != nil) { [weak self] url in
            self?.openURL?(url)
        }
        if let url { shell.show(String(localized: "Saved “\(url.lastPathComponent)”")) }
    }

    public func revert() {
        shell.buffer.revert()
        textChanged()
    }

    public func undoEdits() {
        shell.buffer.undo()
        textChanged()
    }

    // MARK: Errors

    public func showIssue(_ index: Int) {
        let issues = format.issues
        guard !issues.isEmpty else { return }
        let i = (index % issues.count + issues.count) % issues.count
        shell.issueIndex = i
        if !shell.isEditing { shell.contentMode = .text }
        let lines = UTF16Lines(shell.buffer.text)
        let mark = issues[i].textIssue(lines: lines)
        shell.requestReveal(utf16: mark.range.location, length: mark.range.length, select: shell.isEditing)
    }

    // MARK: Files in Folder

    /// Shows another file of the folder in this window's place, as Preview does: the new window takes this
    /// window's frame and sidebar, then this one closes. A file that is already open is brought forward instead,
    /// and a window with unsaved edits stays open. With ⌘ held, or `newWindow`, the file opens in a window of its own.
    func openInPlace(_ url: URL, newWindow: Bool = false) {
        guard !newWindow, !NSEvent.modifierFlags.contains(.command),
              let window = shell.window, !shell.isDirty, let openURLAndWait,
              NSDocumentController.shared.document(for: url) == nil else {
            openURL?(url)
            return
        }
        WindowHandoff.put(.init(frame: window.frame, sidebarMode: shell.sidebarMode,
                                sidebarVisibility: shell.sidebarVisibility, inspectorShown: shell.inspectorShown), for: url)
        Task { @MainActor in
            await openURLAndWait(url)
            WindowHandoff.discard(url)
            let opened = NSDocumentController.shared.document(for: url)?.windowControllers
                .contains { $0.window != nil && $0.window !== window } ?? false
            if opened {
                window.animationBehavior = .none
                window.close()
            }
        }
    }

    // MARK: ReaderCommandTarget

    public var commandState: CommandState {
        var s = CommandState()
        s.family = shell.family
        s.isEditing = shell.isEditing
        s.isDirty = shell.isDirty
        s.isBroken = !format.structuredAvailable
        s.canFix = format.canFix
        s.contentMode = shell.contentMode
        s.structuredAvailable = format.structuredAvailable
        s.dateMode = shell.dateMode
        s.sidebarVisible = shell.sidebarVisibility != .detailOnly
        s.inspectorVisible = shell.inspectorShown
        s.inspectorAvailable = format.inspectorAvailable
        s.sidebarMode = shell.sidebarMode
        s.folderName = shell.fileURL?.deletingLastPathComponent().lastPathComponent
        s.folderFiles = shell.folderFiles.map(\.url)
        s.currentFile = shell.fileURL
        s.hasSearch = shell.hasQuery && shell.matchCount > 0
        s.canExpandAll = format.canExpandAll
        s.canCollapseAll = format.canCollapseAll
        s.canZoomIn = shell.canZoomIn
        s.canZoomOut = shell.canZoomOut
        s.isActualSize = shell.isActualSize
        s.floatingTOC = shell.floatingOutline
        format.fill(&s)
        return s
    }

    public func perform(_ command: ReaderCommand) {
        if format.perform(command) { return }
        switch command {
        case .save: save()
        case .saveAs: saveCopy()
        case .revert: revert()
        case .toggleEdit: setEditing(!shell.isEditing)
        case .finishEditing: setEditing(false)
        case .undoEdits: undoEdits()
        case .find: shell.searchPresented = true
        case .findNext: format.stepMatch(1)
        case .findPrevious: format.stepMatch(-1)
        case .contentMode(let m):
            guard m == .text || format.structuredAvailable else { return }
            shell.contentMode = m
            FileMemory.set(m.rawValue, shell.fileURL, "view")
        case .dateMode(let m): shell.dateMode = m
        case .zoomIn: shell.zoom(1)
        case .zoomOut: shell.zoom(-1)
        case .zoomReset: shell.zoom(nil)
        case .toggleSidebar:
            withAnimation { shell.sidebarVisibility = shell.sidebarVisibility == .detailOnly ? .all : .detailOnly }
        case .toggleInspector:
            if format.inspectorAvailable { withAnimation { shell.inspectorShown.toggle() } }
        case .sidebarMode(let m):
            shell.sidebarMode = m
            if shell.sidebarVisibility == .detailOnly { withAnimation { shell.sidebarVisibility = .all } }
        case .showFilesInSidebar: perform(.sidebarMode(.files))
        case .toggleFloatingTOC:
            shell.floatingOutline.toggle()
            UserDefaults.standard.set(shell.floatingOutline, forKey: Preferences.floatingOutlineKey)
        case .openFile(let url): if url != shell.fileURL { openInPlace(url) }
        case .openFileInNewWindow(let url): openInPlace(url, newWindow: true)
        case .copyWhole: format.copyPrimary()
        default: break
        }
    }
}

/// Writes the front window as a PNG when the app runs with LECTERN_SNAPSHOT=<folder> (documentation screenshots
/// and checking localizations without screen-recording access).
@MainActor enum WindowSnapshot {
    static func write(named name: String, to dir: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title.contains((name as NSString).deletingPathExtension) }) ?? NSApp.keyWindow,
              let view = window.contentView?.superview else { return }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let lang = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(lang).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
