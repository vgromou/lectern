import SwiftUI
import AppKit

/// The reader window shared by the three apps: sidebar with modes, toolbar capsules,
/// search, inspector, floating glass overlays and the lazily created editor.
public struct ReaderWindow<F: ReaderFormat>: View {
    @State private var box: ControllerBox<F>
    @FocusState private var searchFocused: Bool
    private let data: Data
    private let write: (Data) -> Void
    @Environment(\.openDocument) private var openDocument

    /// - Parameters:
    ///   - data: the document's bytes (updates when the file changes on disk).
    ///   - write: stores new bytes in the document (Save).
    ///   - makeFormat: builds the format model for the window's shell state.
    public init(data: Data, fileURL: URL?, family: DocumentFamily, write: @escaping (Data) -> Void, makeFormat: @escaping (ShellState) -> F) {
        self.data = data
        self.write = write
        // SwiftUI may create this view several times for one window and keeps only the first state, so the text is
        // decoded and the model built once, on first use, not in every init (a large file took 150 ms each time).
        _box = State(initialValue: ControllerBox {
            let t0 = ProcessInfo.processInfo.systemUptime
            let text = TextDecoding.load(data, xml: family == .xml).string
            perfMark("window init decode", since: t0)
            return ReaderController(format: makeFormat(ShellState(family: family, fileURL: fileURL, text: text)))
        })
    }

    private var controller: ReaderController<F> { box.controller }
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
            ReaderDetail(controller: controller)
        }
        // With the sidebar showing search results the field sits at the top of the sidebar, above them.
        .modifier(SearchField(controller: controller, inSidebar: searchInSidebar))
        // Applied after the search so it is not scoped over the inspector (that would add a second search field above
        // it), and before the toolbar so the window's items stay over the content. The inspector runs the full
        // height of the window, like the sidebar: with toolbar items of its own it gets its own part of the toolbar,
        // and its button moves above it while it is shown.
        .inspector(isPresented: $shell.inspectorShown) {
            InspectorContent(controller: controller)
                .toolbar {
                    if shell.inspectorShown {
                        ToolbarSpacer(.flexible)
                        ToolbarItem { inspectorButton }
                    }
                }
                .inspectorColumnWidth(min: 240, ideal: 286, max: 400)
        }
        .toolbar(removing: .sidebarToggle)
        .toolbar { toolbar }
        // Focus is requested, not bound through `isPresented`: with the field in the sidebar that binding makes SwiftUI
        // and AppKit flip it back and forth without end, which hung the window.
        .searchFocused($searchFocused)
        .onChange(of: shell.searchPresented) { _, requested in
            guard requested else { return }
            searchFocused = true
            shell.searchPresented = false
        }
        .onChange(of: searchInSidebar) { _, inSidebar in if inSidebar { searchFocused = true } }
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
            shell.searchChanged = { [weak controller] in controller?.queryChanged() }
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
        case .files:
            FolderFilesList(files: shell.folderFiles, current: shell.fileURL,
                            open: { controller.perform(.openFile($0)) },
                            openInNewWindow: { controller.perform(.openFileInNewWindow($0)) })
        case .results: format.resultsView()
        }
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

    private var searchInSidebar: Bool {
        shell.sidebarMode == .results && shell.sidebarVisibility != .detailOnly
    }

    private var inspectorButton: some View {
        Button { controller.perform(.toggleInspector) } label: {
            Label(String(localized: "Inspector"), systemImage: "info.circle")
        }
        .disabled(!format.inspectorAvailable)
        .help(String(localized: "Inspector (⌥⌘I)"))
    }

    private var editButton: some View {
        Button { controller.perform(.toggleEdit) } label: {
            Label(shell.isEditing ? String(localized: "Finish Editing") : String(localized: "Edit Text"),
                  systemImage: shell.isEditing ? "pencil.slash" : "pencil")
        }
        .help(shell.isEditing ? String(localized: "Finish Editing (Esc)") : String(localized: "Edit Source Text"))
    }

    private var sidebarMenu: some View {
        // Only the values this menu shows: reading the whole command state here would rebuild the window, toolbar
        // included, on every selection or view change.
        var st = CommandState()
        st.floatingTOC = shell.floatingOutline
        if shell.family == .markdown { format.fill(&st) }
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
            Divider()
            Toggle(shell.family == .markdown ? String(localized: "Floating Table of Contents") : String(localized: "Floating Structure"),
                   isOn: Binding(get: { st.floatingTOC }, set: { _ in controller.perform(.toggleFloatingTOC) }))
            if shell.family == .markdown {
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
            ViewModeSwitchItem(controller: controller)
        }

        if format.supportsFolding && !shell.isEditing {
            ToolbarItemGroup {
                FoldAllButton(controller: controller, expand: false)
                FoldAllButton(controller: controller, expand: true)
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
            CopyMenu(controller: controller)

            if shell.family != .markdown {
                editButton
                if !shell.inspectorShown { inspectorButton }
            }
        }

        if shell.searchActive {
            ToolbarItem { SearchCounter(controller: controller) }
        }
    }
}

/// Sidebar list of readable files in the document's folder. A click shows the file in this window; ⌘-click or the
/// context menu opens it in a window of its own.
struct FolderFilesList: View {
    let files: [FolderFile]
    let current: URL?
    let open: (URL) -> Void
    let openInNewWindow: (URL) -> Void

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
                    .contextMenu {
                        Button(String(localized: "Open in New Window")) { openInNewWindow(f.url) }
                    }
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

/// The Rendered (Tree) | Source (Text) switch. A native segmented control, so the readable view's segment
/// alone can be disabled while editing or when the file is broken.
/// The window's content with its floating overlays. A view of its own: what changes here (the overlays' heights,
/// loading) then updates only this part of the window, not the toolbar, which takes AppKit tens of milliseconds to lay
/// out again.
private struct ReaderDetail<F: ReaderFormat>: View {
    let controller: ReaderController<F>
    @State private var topOverlayHeight: CGFloat = 0
    @State private var bottomOverlayHeight: CGFloat = 0

    private var format: F { controller.format }
    private var shell: ShellState { controller.shell }

    var body: some View {
        ZStack {
            if controller.isLoading {
                ProgressView().controlSize(.small)
            } else {
                // The tree stays under the editor: building it again on leaving took most of a second on a big file.
                // (The rendered Markdown is not kept: it would render again at every pause in typing.)
                if !shell.isEditing || shell.family != .markdown {
                    ContentLayers(controller: controller).contentLayer(visible: !shell.isEditing)
                }
                if shell.isEditing { editor.zIndex(2) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.overlayInsets, EdgeInsets(top: topOverlayHeight, leading: 0, bottom: bottomOverlayHeight,
                                                 trailing: format.floatingOutlineShown ? FloatingOutline<Int>.railWidth : 0))
        .overlay(alignment: .top) {
            topOverlays.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topOverlayHeight = $0 }
        }
        .overlay(alignment: .bottom) {
            bottomOverlays.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomOverlayHeight = $0 }
        }
    }

    private var editor: some View {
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

}

/// Builds the window's controller the first time it is needed.
private final class ControllerBox<F: ReaderFormat> {
    private var make: (() -> ReaderController<F>)?
    private var built: ReaderController<F>?

    init(_ make: @escaping () -> ReaderController<F>) { self.make = make }

    var controller: ReaderController<F> {
        if let built { return built }
        let c = make!()
        built = c
        make = nil
        return c
    }
}

/// The tree (or rendered page) and the text view. A view once built stays in the window, hidden while the other is
/// shown, so switching only changes which one is visible. Its own view, so a switch updates only this part of the
/// window and not the toolbar.
private struct ContentLayers<F: ReaderFormat>: View {
    let controller: ReaderController<F>
    @State private var builtModes: Set<ContentMode> = []

    var body: some View {
        let format = controller.format
        let shell = controller.shell
        let shown: ContentMode = shell.contentMode == .structured && format.structuredAvailable ? .structured : .text
        ZStack {
            if (builtModes.contains(.structured) || shown == .structured) && format.structuredAvailable {
                format.structuredView().contentLayer(visible: shown == .structured)
            }
            if builtModes.contains(.text) || shown == .text {
                format.textView().contentLayer(visible: shown == .text)
            }
        }
        .onChange(of: shown, initial: true) { _, mode in
            builtModes.insert(mode)
            controller.releaseHiddenFocus()
        }
        .task {
            // A small file builds the other view in the background, so even the first switch is instant.
            guard shell.buffer.text.utf8.count < 1_000_000 else { return }
            try? await Task.sleep(for: .milliseconds(600))
            builtModes.formUnion([.structured, .text])
        }
    }
}

/// Collapse All or Expand All. Its own view: whether it can act depends on the view shown, and reading that here
/// keeps a switch from rebuilding the whole toolbar.
private struct FoldAllButton<F: ReaderFormat>: View {
    let controller: ReaderController<F>
    let expand: Bool

    var body: some View {
        let title = expand ? String(localized: "Expand All") : String(localized: "Collapse All")
        Button { controller.perform(expand ? .expandAll : .collapseAll) } label: {
            Label(title, systemImage: expand ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
        }
        .help(title)
        .disabled(expand ? !controller.format.canExpandAll : !controller.format.canCollapseAll)
    }
}

/// The inspector's content. SwiftUI keeps an inspector's view alive while it is closed, so this builds it only
/// while it is open (and while it slides closed): otherwise every click updated the hidden inspector too.
private struct InspectorContent<F: ReaderFormat>: View {
    let controller: ReaderController<F>
    @State private var live = false

    var body: some View {
        let shown = controller.shell.inspectorShown
        Group {
            if shown || live { controller.format.inspectorView() } else { Color.clear }
        }
        .task(id: shown) {
            if shown {
                live = true
            } else {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { live = false }
            }
        }
    }
}

/// The search field, with what Return does in it. A modifier of its own, so the query is read here and typing
/// does not update the whole window.
private struct SearchField<F: ReaderFormat>: ViewModifier {
    let controller: ReaderController<F>
    let inSidebar: Bool

    func body(content: Content) -> some View {
        @Bindable var shell = controller.shell
        content
            .searchable(text: $shell.query, placement: inSidebar ? .sidebar : .toolbar,
                        prompt: Text(controller.format.searchPrompt))
            .onSubmit(of: .search) {
                let format = controller.format
                if format.submitSearch() { return }
                format.stepMatch(NSEvent.modifierFlags.contains(.shift) ? -1 : 1)
            }
    }
}

/// The toolbar's copy button and menu. Its own view: the items depend on the selection, and reading that in the
/// window would lay the whole toolbar out again on every click.
private struct CopyMenu<F: ReaderFormat>: View {
    let controller: ReaderController<F>

    var body: some View {
        let format = controller.format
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
    }
}

/// "3 of 11" with the previous and next buttons.
private struct SearchCounter<F: ReaderFormat>: View {
    let controller: ReaderController<F>

    var body: some View {
        let shell = controller.shell
        HStack(spacing: 2) {
            Text(shell.searchNote ?? (shell.matchCount == 0 ? String(localized: "No matches") : String(localized: "\(shell.matchIndex + 1) of \(shell.matchCount)", comment: "Search counter")))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            if shell.matchCount > 1 {
                Button { controller.format.stepMatch(-1) } label: { Image(systemName: "chevron.up") }
                    .help(String(localized: "Previous Match (⇧Return)"))
                Button { controller.format.stepMatch(1) } label: { Image(systemName: "chevron.down") }
                    .help(String(localized: "Next Match (Return)"))
            }
        }
        .buttonStyle(.borderless)
    }
}

/// The toolbar's view switch, in its own view so that a switch does not rebuild the rest of the toolbar.
private struct ViewModeSwitchItem<F: ReaderFormat>: View {
    let controller: ReaderController<F>

    var body: some View {
        let shell = controller.shell
        let format = controller.format
        let markdown = shell.family == .markdown
        ViewModeSwitch(
            selection: shell.isEditing || !format.structuredAvailable ? .text : shell.contentMode,
            structured: (markdown ? String(localized: "Rendered") : String(localized: "Tree"), markdown ? "doc.richtext" : "list.bullet.indent"),
            text: (markdown ? String(localized: "Source") : String(localized: "Text"), "chevron.left.forwardslash.chevron.right"),
            structuredEnabled: !shell.isEditing && format.structuredAvailable,
            pick: { controller.perform(.contentMode($0)) })
        .help(String(localized: "View"))
    }
}

extension View {
    /// One of the content views kept in the window. The shown one sits on top and takes the clicks; the hidden one is
    /// transparent and skipped by VoiceOver. (Turning hit testing off and on instead would make SwiftUI take its
    /// AppKit views out of the window and put them back, the very cost this avoids.)
    fileprivate func contentLayer(visible: Bool) -> some View {
        self.opacity(visible ? 1 : 0)
            .zIndex(visible ? 1 : 0)
            .accessibilityHidden(!visible)
    }
}

struct ViewModeSwitch: NSViewRepresentable {
    let selection: ContentMode
    let structured: (title: String, symbol: String)
    let text: (title: String, symbol: String)
    let structuredEnabled: Bool
    let pick: (ContentMode) -> Void

    func makeNSView(context: Context) -> NSSegmentedControl {
        let c = NSSegmentedControl(images: [
            NSImage(systemSymbolName: structured.symbol, accessibilityDescription: structured.title) ?? NSImage(),
            NSImage(systemSymbolName: text.symbol, accessibilityDescription: text.title) ?? NSImage(),
        ], trackingMode: .selectOne, target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        c.setToolTip(structured.title, forSegment: 0)
        c.setToolTip(text.title, forSegment: 1)
        c.setAccessibilityLabel(String(localized: "View"))
        return c
    }

    func updateNSView(_ c: NSSegmentedControl, context: Context) {
        context.coordinator.pick = pick
        // Only touch what changed: setting an image or the selection again makes the toolbar lay itself out anew
        // and cuts short the control's own glass animation.
        if context.coordinator.structuredEnabled != structuredEnabled {
            context.coordinator.structuredEnabled = structuredEnabled
            c.setEnabled(structuredEnabled, forSegment: 0)
            // The toolbar draws its own glass for the control and does not dim a disabled segment, so the icon
            // itself is drawn in the disabled colour.
            c.setImage(Self.image(structured, enabled: structuredEnabled), forSegment: 0)
        }
        let segment = selection == .structured ? 0 : 1
        if c.selectedSegment != segment { c.selectedSegment = segment }
    }

    static func image(_ item: (title: String, symbol: String), enabled: Bool) -> NSImage {
        let base = NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.title) ?? NSImage()
        guard !enabled else { return base }
        let dim = base.withSymbolConfiguration(.init(paletteColors: [.tertiaryLabelColor])) ?? base
        dim.isTemplate = false
        return dim
    }

    func makeCoordinator() -> Coordinator { Coordinator(pick: pick) }

    final class Coordinator: NSObject {
        var pick: (ContentMode) -> Void
        var structuredEnabled: Bool?
        init(pick: @escaping (ContentMode) -> Void) { self.pick = pick }
        @objc func changed(_ sender: NSSegmentedControl) { pick(sender.selectedSegment == 0 ? .structured : .text) }
    }
}
