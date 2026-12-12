import SwiftUI

/// Menu bar commands shared by the three apps. They act on the focused reader window.
public struct ReaderCommands: Commands {
    let family: DocumentFamily
    @FocusedValue(\.readerTarget) private var box: ReaderTargetBox?

    public init(family: DocumentFamily) {
        self.family = family
    }

    private var target: (any ReaderCommandTarget)? { box?.target }
    private var state: CommandState { target?.commandState ?? CommandState() }
    private func run(_ c: ReaderCommand) { target?.perform(c) }

    private var wholeName: String {
        switch family {
        case .json: state.isYAML ? String(localized: "Copy Whole YAML") : String(localized: "Copy Whole JSON")
        case .xml: state.isPlist ? String(localized: "Copy Whole Property List") : String(localized: "Copy Whole XML")
        case .markdown: String(localized: "Copy as Markdown")
        }
    }

    public var body: some Commands {
        SidebarCommands()

        CommandGroup(replacing: .saveItem) {
            Button(String(localized: "Save")) { run(.save) }
                .keyboardShortcut("s")
                .disabled(target == nil || !state.isDirty)
            Button(String(localized: "Save As…")) { run(.saveAs) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(target == nil)
            Button(String(localized: "Revert to Saved")) { run(.revert) }
                .disabled(target == nil || !state.isDirty)
        }

        CommandGroup(after: .newItem) {
            if let folder = state.folderName, !state.folderFiles.isEmpty {
                Divider()
                Section(String(localized: "Files in “\(folder)”")) {
                    ForEach(state.folderFiles.prefix(20), id: \.self) { url in
                        Button {
                            run(.openFile(url))
                        } label: {
                            if url == state.currentFile {
                                Label(url.lastPathComponent, systemImage: "checkmark")
                            } else {
                                Text(url.lastPathComponent)
                            }
                        }
                    }
                }
                Button(String(localized: "Show Files in Sidebar")) { run(.showFilesInSidebar) }
                    .disabled(state.sidebarVisible && state.sidebarMode == .files)
            }
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button(state.isEditing ? String(localized: "Finish Editing") : String(localized: "Edit Text")) {
                run(.toggleEdit)
            }
            .keyboardShortcut("e", modifiers: [.command])
            .disabled(target == nil)
            if family != .markdown {
                Button(String(localized: "Copy Path")) { run(.copyPath) }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                    .disabled(target == nil || state.selectionCount == 0 || state.isBroken)
            }
            Button(wholeName) { run(family == .markdown ? .copyMarkdown : .copyWhole) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(target == nil)
            if family == .markdown {
                Button(String(localized: "Copy as Plain Text")) { run(.copyPlainText) }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                    .disabled(target == nil)
                Button(String(localized: "Copy as Rich Text")) { run(.copyRichText) }
                    .disabled(target == nil)
            }
        }

        CommandGroup(after: .textEditing) {
            Divider()
            Button(String(localized: "Find…")) { run(.find) }
                .keyboardShortcut("f")
                .disabled(target == nil)
            Button(String(localized: "Find Next")) { run(.findNext) }
                .keyboardShortcut("g")
                .disabled(target == nil || !state.hasSearch)
            Button(String(localized: "Find Previous")) { run(.findPrevious) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(target == nil || !state.hasSearch)
            if family != .markdown {
                Button(String(localized: "Go to Path…")) { run(.goToPath) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(target == nil || state.isBroken)
            }
        }

        CommandGroup(before: .sidebar) {
            viewMenu
            Divider()
        }
    }

    @ViewBuilder private var viewMenu: some View {
        let s = state
        switch family {
        case .markdown:
            Toggle(String(localized: "Rendered"), isOn: binding(s.contentMode == .structured) { run(.contentMode(.structured)) })
                .keyboardShortcut("1")
                .disabled(s.isEditing)
            Toggle(String(localized: "Source"), isOn: binding(s.contentMode == .text) { run(.contentMode(.text)) })
                .keyboardShortcut("2")
            Divider()
            Toggle(String(localized: "Floating Table of Contents"), isOn: binding(s.floatingTOC) { run(.toggleFloatingTOC) })
                .keyboardShortcut("t", modifiers: [.command, .option])
            Toggle(String(localized: "Narrow Column"), isOn: binding(!s.wideColumn) { run(.columnWidth(wide: false)) })
            Toggle(String(localized: "Full Width"), isOn: binding(s.wideColumn) { run(.columnWidth(wide: true)) })
        case .json, .xml:
            Toggle(String(localized: "Tree"), isOn: binding(s.contentMode == .structured) { run(.contentMode(.structured)) })
                .keyboardShortcut("1")
                .disabled(!s.structuredAvailable || s.isEditing)
            Toggle(String(localized: "Text"), isOn: binding(s.contentMode == .text) { run(.contentMode(.text)) })
                .keyboardShortcut("2")
            Divider()
            Toggle(String(localized: "Floating Structure"), isOn: binding(s.floatingTOC) { run(.toggleFloatingTOC) })
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(!s.structuredAvailable)
            Divider()
            Button(String(localized: "Expand All")) { run(.expandAll) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(target == nil || s.isEditing || !s.canExpandAll)
            Button(String(localized: "Collapse All")) { run(.collapseAll) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(target == nil || s.isEditing || !s.canCollapseAll)
            Divider()
            Toggle(String(localized: "Time: Local"), isOn: binding(s.dateMode == .local) { run(.dateMode(.local)) })
                .disabled(!s.hasDates)
            Toggle(String(localized: "Time: Original"), isOn: binding(s.dateMode == .original) { run(.dateMode(.original)) })
                .disabled(!s.hasDates)
            if family == .json {
                Toggle(String(localized: "Sort Keys Alphabetically"), isOn: binding(s.sortKeys) { run(.toggleSortKeys) })
            } else {
                Toggle(String(localized: "Comments"), isOn: binding(s.showComments) { run(.toggleComments) })
                    .disabled(s.isPlist)
            }
            Toggle(String(localized: "Text As in File"), isOn: binding(s.rawText) { run(.toggleRawText) })
                .disabled(!s.rawTextAvailable)
        }
        Divider()
        Button(String(localized: "Zoom In")) { run(.zoomIn) }.keyboardShortcut("+")
            .disabled(target == nil || !s.canZoomIn)
        Button(String(localized: "Zoom Out")) { run(.zoomOut) }.keyboardShortcut("-")
            .disabled(target == nil || !s.canZoomOut)
        Button(String(localized: "Actual Size")) { run(.zoomReset) }.keyboardShortcut("0")
            .disabled(target == nil || s.isActualSize)
        Divider()
        Button(s.inspectorVisible ? String(localized: "Hide Inspector") : String(localized: "Show Inspector")) { run(.toggleInspector) }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(target == nil || !s.inspectorAvailable)
    }

    private func binding(_ value: Bool, _ action: @escaping () -> Void) -> Binding<Bool> {
        Binding(get: { value }, set: { _ in action() })
    }
}
