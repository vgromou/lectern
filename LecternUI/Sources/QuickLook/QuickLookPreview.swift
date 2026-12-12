import SwiftUI
import AppKit

/// Builds the Quick Look preview for a file: the app's readable view in a compact layout.
public enum QuickLookPreview {
    /// Larger files are not parsed in Quick Look, only their beginning is shown. A 312 MB file opens fully in a
    /// second or two, so the limit only guards the extension's memory against files of gigabytes.
    public static let fullPreviewLimit = 1024 * 1024 * 1024
    /// How much of a larger file the preview shows, as text.
    public static let headBytes = 256 * 1024

    /// The preview of the file at `url`: the compact reader, or for a large file the beginning of it as text.
    public static func view(url: URL, family: DocumentFamily, limit: Int = fullPreviewLimit) throws -> AnyView {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > limit else {
            return AnyView(view(data: try Data(contentsOf: url), url: url, family: family))
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var head = try handle.read(upToCount: headBytes) ?? Data()
        // End on a whole line, so no character is cut in half.
        if let newline = head.lastIndex(of: 0x0A) { head = head[..<newline] }
        return AnyView(LargeFilePreview(head: TextDecoding.load(Data(head), xml: family == .xml).string, size: size, family: family))
    }

    public static func view(data: Data, url: URL, family: DocumentFamily) -> some View {
        Group {
            switch family {
            case .json: CompactPreview(data: data, url: url, family: family) { JSONFormat(shell: $0) }
            case .xml: CompactPreview(data: data, url: url, family: family) { XMLFormat(shell: $0) }
            case .markdown: CompactPreview(data: data, url: url, family: family) { MarkdownFormat(shell: $0) }
            }
        }
    }
}

/// Compact reader for Quick Look: always opens in the readable view (tree or rendered text), with a
/// two-icon switch in the corner, a short ⇧ to switch, a 0.7 s HUD, a "damaged" capsule for broken
/// files. No sidebar, toolbar or editor; Quick Look's own title bar has the button that opens the app.
struct CompactPreview<F: ReaderFormat>: View {
    @State private var format: F
    @State private var loaded = false
    @State private var hud: String?
    @State private var hudID = UUID()
    @State private var topHeight: CGFloat = 0
    private let text: String

    init(data: Data, url: URL, family: DocumentFamily, make: (ShellState) -> F) {
        let text = TextDecoding.load(data, xml: family == .xml).string
        let shell = ShellState(family: family, fileURL: url, text: text)
        shell.isPreview = true
        shell.sidebarVisibility = .detailOnly
        shell.contentMode = .structured
        self.text = text
        _format = State(initialValue: make(shell))
    }

    private var shell: ShellState { format.shell }
    private var family: DocumentFamily { shell.family }
    private var broken: Bool { loaded && !format.structuredAvailable }

    var body: some View {
        ZStack {
            if !loaded {
                ProgressView().controlSize(.small)
            } else if shell.contentMode == .structured && format.structuredAvailable {
                format.structuredView()
            } else {
                format.textView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.overlayInsets, EdgeInsets(top: topHeight, leading: 0, bottom: 0,
                                                 trailing: loaded && format.floatingOutlineShown ? FloatingOutline<Int>.railWidth : 0))
        .overlay(alignment: .top) {
            HStack(alignment: .top) {
                if broken {
                    GlassCapsule {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(String(localized: "File is damaged · \(format.issues.count) errors"))
                            .font(.callout.weight(.semibold))
                    }
                    .foregroundStyle(Palette.color("ErrorText"))
                }
                Spacer()
            }
            .padding(10)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = broken ? $0 : 0 }
        }
        .overlay(alignment: .bottomTrailing) { modeSwitch.padding(12) }
        .overlay {
            if let hud {
                Text(hud)
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 14))
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .background(ShiftTapDetector(polling: true, isBlocked: { isPageInputFocused }) { toggle() })
        .task {
            await format.reload(text)
            if !format.structuredAvailable { shell.contentMode = .text }
            loaded = true
        }
    }

    private var isPageInputFocused: Bool { (format as? MarkdownFormat)?.renderer.pageInputFocused ?? false }

    private var readableName: String { family == .markdown ? String(localized: "Rendered") : String(localized: "Tree") }
    private var sourceName: String { family == .markdown ? String(localized: "Source") : String(localized: "Text") }

    private var modeSwitch: some View {
        HStack(spacing: 2) {
            Button { setMode(.structured) } label: {
                Image(systemName: family == .markdown ? "doc.richtext" : "list.bullet.indent")
                    .frame(width: 26, height: 22)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(shell.contentMode == .structured ? Color.accentColor : Color.secondary)
            .disabled(broken)
            .help(broken ? String(localized: "\(readableName) isn’t available: the file is damaged") : readableName + " · ⇧")
            .accessibilityLabel(readableName)
            Button { setMode(.text) } label: {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .frame(width: 26, height: 22)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(shell.contentMode == .text ? Color.accentColor : Color.secondary)
            .help(sourceName + " · ⇧")
            .accessibilityLabel(sourceName)
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
        .opacity(loaded ? 1 : 0)
    }

    private func toggle() {
        guard loaded, !broken else { return }
        setMode(shell.contentMode == .structured ? .text : .structured)
    }

    private func setMode(_ m: ContentMode) {
        guard loaded, m != shell.contentMode, m == .text || format.structuredAvailable else { return }
        if !format.perform(.contentMode(m)) { shell.contentMode = m }
        let label = m == .structured ? readableName : sourceName
        let id = UUID()
        hudID = id
        withAnimation(.easeOut(duration: 0.15)) { hud = label }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            if hudID == id { withAnimation(.easeIn(duration: 0.2)) { hud = nil } }
        }
    }
}

/// Quick Look for a file too large to parse there: its first lines as text, and a note saying so.
struct LargeFilePreview: View {
    let head: String
    let size: Int
    let family: DocumentFamily
    @State private var topHeight: CGFloat = 0

    var body: some View {
        SourceTextView(text: head, wraps: family == .markdown, syntax: SyntaxDecorations(version: 1, tokens: tokens))
            .environment(\.overlayInsets, EdgeInsets(top: topHeight, leading: 0, bottom: 0, trailing: 0))
            .overlay(alignment: .top) {
                HStack {
                    GlassCapsule {
                        Image(systemName: "doc.text.magnifyingglass")
                        Text(String(localized: "Large file · \(Formatting.fileSize(size)) · showing the beginning",
                                    comment: "Quick Look note on a file too large to preview whole"))
                            .font(.callout.weight(.semibold))
                    }
                    .help(String(localized: "Open the file in Lectern to see all of it."))
                    Spacer()
                }
                .padding(10)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = $0 }
            }
    }

    private var tokens: [SyntaxToken] {
        switch family {
        case .json: JSONLexer.tokens(head)
        case .xml: XMLLexer.tokens(head)
        case .markdown: MarkdownLexer.tokens(head)
        }
    }
}
