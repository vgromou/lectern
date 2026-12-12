import SwiftUI
import AppKit

/// The reader window shared by the three apps: sidebar with modes, toolbar capsules,
/// search, inspector, floating glass overlays and the lazily created editor.
public struct ReaderWindow<F: ReaderFormat>: View {
    @State private var controller: ReaderController<F>
    @State private var topOverlayHeight: CGFloat = 0
    @State private var bottomOverlayHeight: CGFloat = 0
    private let data: Data
    private let write: (Data) -> Void
    @Environment(\.openDocument) private var openDocument

    /// - Parameters:
    ///   - data: the document's bytes (updates when the file changes on disk).
    ///   - write: stores new bytes in the document (Save).
    ///   - makeFormat: builds the format model for the window's shell state.
    public init(data: Data, fileURL: URL?, family: DocumentFamily, write: @escaping (Data) -> Void, makeFormat: (ShellState) -> F) {
        self.data = data
        self.write = write
        let t0 = ProcessInfo.processInfo.systemUptime
        let text = TextDecoding.load(data, xml: family == .xml).string
        perfMark("window init decode", since: t0)
        let shell = ShellState(family: family, fileURL: fileURL, text: text)
        _controller = State(initialValue: ReaderController(format: makeFormat(shell)))
    }

    private var format: F { controller.format }
    private var shell: ShellState { controller.shell }

    public var body: some View {
        @Bindable var shell = shell
        NavigationSplitView(columnVisibility: $shell.sidebarVisibility) {
            sidebar
                .toolbar(removing: .sidebarToggle)
                .toolbar {
                    // Like Preview: the sidebar button with its menu sits above the sidebar while it is shown.
                    ToolbarSpacer(.flexible)
                    ToolbarItem { sidebarMenu }
                }
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 380)
        } detail: {
            detail
        }
        // Outside the split view the inspector runs the full height of the window, under the toolbar's glass,
        // as in Preview, instead of starting below the toolbar with a hard edge.
        .inspector(isPresented: $shell.inspectorShown) {
            format.inspectorView()
                .inspectorColumnWidth(min: 240, ideal: 286, max: 400)
        }
        .toolbar(removing: .sidebarToggle)
        .toolbar { toolbar }
        .searchable(text: $shell.query, isPresented: $shell.searchPresented, placement: .toolbar, prompt: Text(format.searchPrompt))
        .onSubmit(of: .search) {
            if format.submitSearch() { return }
            format.stepMatch(NSEvent.modifierFlags.contains(.shift) ? -1 : 1)
        }
        .onChange(of: shell.query) { controller.queryChanged() }
        .onChange(of: shell.searchScope) { controller.queryChanged() }
        .navigationSubtitle(subtitle)
        .background(WindowReader { window in
            shell.attach(to: window)
            DispatchQueue.main.async { DefaultApp.offerOnce(shell.family, in: window) }
        })
        .focusedSceneValue(\.readerTarget, ReaderTargetBox(target: controller))
        .onChange(of: shell.buffer.version) { controller.textChanged() }
        .onChange(of: data) { _, new in
            shell.buffer.reload(TextDecoding.load(new, xml: shell.family == .xml).string)
        }
        .task {
            controller.write = write
            let open = openDocument
            controller.openURL = { url in Task { try? await open(at: url) } }
            controller.openURLAndWait = { url in try? await open(at: url) }
            shell.openDocument = controller.openURL
            await controller.initialLoad()
        }
    }

    // MARK: Sidebar

    @ViewBuilder private var sidebar: some View {
        switch shell.sidebarMode {
        case .structure: format.outlineView()
        case .files: FolderFilesList(files: shell.folderFiles, current: shell.fileURL) { controller.perform(.openFile($0)) }
        case .results: format.resultsView()
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        ZStack {
            if controller.isLoading {
                ProgressView().controlSize(.small)
            } else if shell.isEditing {
                SourceTextView(
                    text: shell.buffer.text,
                    isEditable: true,
                    wraps: shell.family == .markdown,
                    fontSize: shell.fontSize,
                    syntax: controller.editorSyntax,
                    reveal: shell.reveal,
                    onTextChange: { shell.buffer.text = $0 },
                    onEscape: { controller.setEditing(false) }
                )
                .accessibilityLabel(String(localized: "Editor"))
            } else if shell.contentMode == .structured && format.structuredAvailable {
                format.structuredView()
            } else {
                format.textView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.overlayInsets, EdgeInsets(top: topOverlayHeight, leading: 0, bottom: bottomOverlayHeight, trailing: 0))
        .overlay(alignment: .top) {
            topOverlays.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topOverlayHeight = $0 }
        }
        .overlay(alignment: .bottom) {
            bottomOverlays.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomOverlayHeight = $0 }
        }
    }

    @ViewBuilder private var topOverlays: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if !shell.isEditing && !format.issues.isEmpty && !controller.isLoading {
                    ErrorCapsule(
                        issues: format.issues, index: shell.issueIndex, canFix: format.canFix, fixCount: format.fixCount,
                        extraActions: format.errorActions, hasEdits: shell.isDirty,
                        showIssue: { controller.showIssue($0) },
                        fix: { controller.perform(.fix) },
                        undo: { controller.undoEdits() },
                        edit: { controller.setEditing(true) })
                }
                if !shell.isEditing && shell.isDirty {
                    DirtyCapsule(
                        title: dirtyTitle, details: shell.buffer.fixDescription?.joined(separator: "\n"),
                        undo: { controller.undoEdits() }, save: { controller.save() }, saveAs: { controller.saveCopy() })
                }
            }
        }
        .padding(.top, 10)
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var bottomOverlays: some View {
        VStack(spacing: 10) {
            if let toast = shell.toast {
                ToastView(toast: toast)
            }
            if !shell.isEditing && !controller.isLoading {
                GlassEffectContainer(spacing: 8) {
                    format.statusView()
                }
            }
        }
        .padding(.bottom, 12)
        .padding(.horizontal, 14)
        .animation(.snappy, value: shell.toast)
    }

    private var dirtyTitle: String {
        if let fixes = shell.buffer.fixDescription {
            return String(localized: "Fixed: \(fixes.count) changes")
        }
        return String(localized: "Edited")
    }

    private var subtitle: String {
        var parts: [String] = []
        if shell.isDirty { parts.append(String(localized: "Edited")) }
        parts.append(Formatting.fileSize(shell.buffer.text.utf8.count))
        let stats = format.statsText
        if !stats.isEmpty { parts.append(stats) }
        if shell.parseSeconds > 0 { parts.append(Formatting.parseTime(shell.parseSeconds)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Toolbar

    private var editButton: some View {
        Button { controller.perform(.toggleEdit) } label: {
            Label(shell.isEditing ? String(localized: "Finish Editing") : String(localized: "Edit Text"),
                  systemImage: shell.isEditing ? "pencil.slash" : "pencil")
        }
        .help(shell.isEditing ? String(localized: "Finish Editing (Esc)") : String(localized: "Edit Source Text"))
    }

    private var sidebarMenu: some View {
        let st = controller.commandState
        // AppKit keeps a toolbar menu once built: a new identity for every state rebuilds it, so the checkmarks follow.
        let menuState = "\(shell.sidebarMode)|\(shell.sidebarVisibility == .detailOnly)|\(st.floatingTOC)|\(st.wideColumn)"
        return Menu {
            Button(shell.sidebarVisibility == .detailOnly ? String(localized: "Show Sidebar") : String(localized: "Hide Sidebar")) {
                controller.perform(.toggleSidebar)
            }
            Divider()
            Section(String(localized: "Sidebar")) {
                sidebarModeToggle(format.outlineTitle, .structure)
                sidebarModeToggle(String(localized: "Files in Folder"), .files)
                    .disabled(shell.fileURL == nil)
                sidebarModeToggle(String(localized: "Search Results"), .results)
            }
            if shell.family == .markdown {
                Divider()
                Toggle(String(localized: "Floating Table of Contents"), isOn: Binding(get: { st.floatingTOC }, set: { _ in controller.perform(.toggleFloatingTOC) }))
                Divider()
                Toggle(String(localized: "Narrow Column"), isOn: Binding(get: { !st.wideColumn }, set: { _ in controller.perform(.columnWidth(wide: false)) }))
                Toggle(String(localized: "Full Width"), isOn: Binding(get: { st.wideColumn }, set: { _ in controller.perform(.columnWidth(wide: true)) }))
            }
        } label: {
            Label(String(localized: "Sidebar"), systemImage: "sidebar.left")
        } primaryAction: {
            controller.perform(.toggleSidebar)
        }
        .help(String(localized: "Sidebar"))
        .id(menuState)
    }

    private func sidebarModeToggle(_ title: String, _ mode: SidebarMode) -> some View {
        Toggle(title, isOn: Binding(get: { shell.sidebarMode == mode }, set: { _ in controller.perform(.sidebarMode(mode)) }))
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker(String(localized: "View"), selection: Binding(get: { shell.isEditing ? .text : shell.contentMode }, set: { controller.perform(.contentMode($0)) })) {
                Label(shell.family == .markdown ? String(localized: "Rendered") : String(localized: "Tree"),
                      systemImage: shell.family == .markdown ? "doc.richtext" : "list.bullet.indent")
                    .tag(ContentMode.structured)
                Label(shell.family == .markdown ? String(localized: "Source") : String(localized: "Text"),
                      systemImage: "chevron.left.forwardslash.chevron.right")
                    .tag(ContentMode.text)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .disabled(shell.isEditing || !format.structuredAvailable)
            .help(String(localized: "View"))
        }

        if format.supportsFolding && !shell.isEditing {
            ToolbarItemGroup {
                Button { controller.perform(.collapseAll) } label: {
                    Label(String(localized: "Collapse All"), systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .help(String(localized: "Collapse All"))
                .disabled(!format.canCollapseAll)
                Button { controller.perform(.expandAll) } label: {
                    Label(String(localized: "Expand All"), systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .help(String(localized: "Expand All"))
                .disabled(!format.canExpandAll)
            }
        }

        if shell.isEditing && !format.issues.isEmpty {
            ToolbarItem {
                let issue = format.issues[min(shell.issueIndex, format.issues.count - 1)]
                Menu {
                    ForEach(Array(format.issues.prefix(30).enumerated()), id: \.offset) { i, iss in
                        Button(String(localized: "Line \(iss.line): \(iss.localizedMessage)")) { controller.showIssue(i) }
                    }
                } label: {
                    Label(String(localized: "Line \(issue.line)", comment: "Toolbar error menu in the editor"), systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(Palette.color("ErrorText"))
                } primaryAction: {
                    controller.showIssue(shell.issueIndex)
                }
                .help(issue.localizedMessage)
            }
        }

        if shell.family == .markdown {
            ToolbarSpacer(.fixed)
            ToolbarItem {
                editButton
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Button { controller.perform(.zoomOut) } label: { Label(String(localized: "Zoom Out"), systemImage: "minus.magnifyingglass") }
                    .help(String(localized: "Zoom Out (⌘−)"))
                    .disabled(!shell.canZoomOut)
                Button { controller.perform(.zoomReset) } label: { Label(String(localized: "Actual Size"), systemImage: "1.magnifyingglass") }
                    .help(String(localized: "Actual Size (⌘0)"))
                    .disabled(shell.isActualSize)
                Button { controller.perform(.zoomIn) } label: { Label(String(localized: "Zoom In"), systemImage: "plus.magnifyingglass") }
                    .help(String(localized: "Zoom In (⌘+)"))
                    .disabled(!shell.canZoomIn)
            }
        }

        ToolbarSpacer(.fixed)

        ToolbarItemGroup {
            Menu {
                ForEach(format.copyMenuItems()) { item in
                    if item.separatorBefore { Divider() }
                    Button(item.title, action: item.action)
                        .keyboardShortcut(item.shortcut)
                        .disabled(!item.isEnabled)
                }
            } label: {
                Label(String(localized: "Copy"), systemImage: "doc.on.doc")
            } primaryAction: {
                format.copyPrimary()
            }
            .help(format.copyPrimaryTitle)

            if shell.family != .markdown {
                editButton

                Button { controller.perform(.toggleInspector) } label: {
                    Label(String(localized: "Inspector"), systemImage: "info.circle")
                }
                .disabled(!format.inspectorAvailable)
                .help(String(localized: "Inspector (⌥⌘I)"))
            }
        }

        if shell.hasQuery {
            ToolbarItem {
                HStack(spacing: 2) {
                    Text(shell.searchNote ?? (shell.matchCount == 0 ? String(localized: "No matches") : String(localized: "\(shell.matchIndex + 1) of \(shell.matchCount)", comment: "Search counter")))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                    if shell.matchCount > 1 {
                        Button { format.stepMatch(-1) } label: { Image(systemName: "chevron.up") }
                            .help(String(localized: "Previous Match (⇧Return)"))
                        Button { format.stepMatch(1) } label: { Image(systemName: "chevron.down") }
                            .help(String(localized: "Next Match (Return)"))
                    }
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

/// Sidebar list of readable files in the document's folder.
struct FolderFilesList: View {
    let files: [FolderFile]
    let current: URL?
    let open: (URL) -> Void

    var body: some View {
        List(selection: Binding<URL?>(get: { current }, set: { if let u = $0 { open(u) } })) {
            Section(String(localized: "Files in Folder")) {
                ForEach(files) { f in
                    HStack {
                        Image(systemName: "doc.text")
                            .foregroundStyle(.tint)
                        Text(f.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if f.isBroken {
                            Text(String(localized: "error", comment: "Badge on a broken file in the sidebar"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.color("ErrorText"))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Palette.color("ErrorBackground"), in: .capsule)
                                .help(String(localized: "The file has a parse error"))
                        } else {
                            Text(f.kind).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .tag(f.url)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if files.isEmpty {
                Text(String(localized: "No other files"))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
