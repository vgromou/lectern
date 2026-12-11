import SwiftUI
import WebKit
import AppKit

/// The rendered document with the floating table of contents.
struct MarkdownRenderedView: View {
    let model: MarkdownFormat
    @Environment(\.overlayInsets) private var insets

    var body: some View {
        WebView(model.renderer.page)
            .webViewBackForwardNavigationGestures(.disabled)
            .webViewLinkPreviews(.disabled)
            .accessibilityLabel(String(localized: "Rendered document"))
            .onChange(of: insets, initial: true) { _, new in
                model.renderer.setInsets(top: new.top, bottom: new.bottom)
            }
            .onChange(of: model.renderer.isReady) { model.renderer.setInsets(top: insets.top, bottom: insets.bottom) }
            .modifier(MarkdownChrome(model: model))
    }
}

/// The Markdown source with highlighting (code inside fences by language).
struct MarkdownSourcePane: View {
    let model: MarkdownFormat

    var body: some View {
        SourceTextView(
            text: model.text, wraps: true, fontSize: model.shell.fontSize, syntax: model.sourceSyntax,
            search: SearchDecorations(matches: model.sourceMatches, current: model.sourceMatches.isEmpty ? nil : model.shell.matchIndex),
            reveal: model.shell.reveal,
            onTopLine: { model.sourceTopLine($0) })
            .accessibilityLabel(String(localized: "Markdown source"))
            .modifier(MarkdownChrome(model: model))
    }
}

/// Floating table of contents and the ⇧ tap, shared by both views.
struct MarkdownChrome: ViewModifier {
    let model: MarkdownFormat

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .trailing) {
                if model.floatingTOC && !(model.shell.sidebarVisibility != .detailOnly && model.shell.sidebarMode == .structure) {
                    FloatingTOC(entries: model.tocEntries, active: model.activeHeading) { model.go(to: $0) }
                        .padding(.trailing, 10)
                }
            }
            .background(ShiftTapDetector(isBlocked: { model.renderer.pageInputFocused }) { model.toggleContentMode() })
    }
}

/// Notion-like contents: thin dashes at the right edge that open into a glass panel on hover.
struct FloatingTOC: View {
    let entries: [TOCEntry]
    let active: String?
    let go: (String) -> Void
    @State private var hover = false
    @State private var height: CGFloat = 600

    var body: some View {
        Group {
            if entries.count > 1 {
                ZStack(alignment: .trailing) {
                    if hover { panel.transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing))) } else { rail }
                }
                .onHover { inside in withAnimation(.snappy(duration: 0.2)) { hover = inside } }
            }
        }
        .frame(maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }

    private var maxPanelHeight: CGFloat { max(160, height / 3) }

    private var rail: some View {
        let step: CGFloat = min(8, max(3, (height * 0.5) / CGFloat(max(1, entries.count))))
        return VStack(alignment: .trailing, spacing: 0) {
            ForEach(entries) { e in
                Capsule()
                    .fill(e.hits > 0 ? Palette.color("SearchCurrent") : (e.slug == active ? Color.primary : Color.secondary.opacity(0.45)))
                    .frame(width: e.level <= 2 ? 18 : 11, height: 2.5)
                    .frame(height: step)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Table of Contents"))
        .accessibilityAddTraits(.isButton)
    }

    private var panel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(entries) { e in
                        Button { go(e.slug) } label: {
                            HStack(spacing: 6) {
                                Text(e.title)
                                    .font(e.level <= 2 ? .callout.weight(e.slug == active ? .semibold : .medium) : .callout.weight(e.slug == active ? .semibold : .regular))
                                    .foregroundStyle(e.slug == active ? Color.accentColor : (e.level <= 2 ? Color.primary : Color.secondary))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if e.hits > 0 {
                                    Text("\(e.hits)")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(Palette.color("SearchCurrent"))
                                }
                            }
                            .padding(.leading, e.level <= 2 ? 8 : 22)
                            .padding(.trailing, 8)
                            .padding(.vertical, 4)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .id(e.slug)
                    }
                }
                .padding(.vertical, 8)
            }
            .frame(width: 250)
            .frame(maxHeight: maxPanelHeight)
            .fixedSize(horizontal: false, vertical: true)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .onAppear { if let active { proxy.scrollTo(active, anchor: .center) } }
        }
    }
}

/// Contents in the sidebar: headings with the active one selected and match counts.
struct MarkdownTOCSidebar: View {
    let model: MarkdownFormat

    var body: some View {
        let entries = model.tocEntries
        List(selection: Binding<String?>(get: { model.activeHeading }, set: { if let s = $0 { model.go(to: s) } })) {
            Section(model.outlineTitle) {
                ForEach(entries) { e in
                    HStack {
                        Text(e.title)
                            .font(e.level <= 2 ? .body : .callout)
                            .foregroundStyle(e.level <= 2 ? .primary : .secondary)
                            .lineLimit(1)
                            .padding(.leading, e.level <= 2 ? 0 : 12)
                        Spacer()
                        if e.hits > 0 {
                            Text("\(e.hits)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Palette.color("SearchCurrent"))
                                .help(String(localized: "\(e.hits) matches"))
                        }
                    }
                    .tag(e.slug)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if entries.isEmpty {
                Text(String(localized: "No headings")).foregroundStyle(.secondary)
            }
        }
    }
}

/// Search results with context; a click goes to the match.
struct MarkdownResultsSidebar: View {
    let model: MarkdownFormat

    var body: some View {
        List {
            Section(String(localized: "Search Results")) {
                ForEach(model.hits) { h in
                    Button { model.showMatch(h.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            if !h.sectionTitle.isEmpty {
                                Text(h.sectionTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            (Text((h.before.count >= 28 ? "…" : "") + h.before) + Text(h.hit).bold().foregroundColor(.primary) + Text(h.after + "…"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 2)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(h.id == model.shell.matchIndex ? Color.accentColor.opacity(0.12) : nil)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.hits.isEmpty {
                Text(model.shell.hasQuery ? String(localized: "Nothing found") : String(localized: "Search in the search field; matches appear here with context."))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }
}

/// Bottom-left "Dialect: Auto ▾" capsule with notes, and the count of constructs left as plain text.
struct MarkdownStatusBar: View {
    let model: MarkdownFormat

    var body: some View {
        HStack(spacing: 8) {
            FormatMenuCapsule(
                label: String(localized: "Dialect: \(model.dialect.displayName)"),
                note: model.dialectNote,
                choices: MarkdownDialect.allCases.map { ($0, $0 == .auto ? String(localized: "Auto") : $0.displayName, nil as String?) },
                selection: model.dialect,
                pick: { model.setDialect($0) })
            let missing = model.unrecognized
            if !missing.isEmpty {
                Text(String(localized: "Not recognized: \(missing.count)"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .glassEffect(.regular, in: .capsule)
                    .help(String(localized: "Constructs this dialect doesn’t understand and shows as plain text"))
            }
            Spacer()
        }
    }
}

/// Detects a short tap of ⇧ alone (pressed and released within 0.4 s, no other key or click),
/// while the window is key and no text field has focus.
struct ShiftTapDetector: NSViewRepresentable {
    let isBlocked: () -> Bool
    let action: () -> Void

    func makeNSView(context: Context) -> TapView {
        let v = TapView()
        v.isBlocked = isBlocked
        v.action = action
        return v
    }

    func updateNSView(_ v: TapView, context: Context) {
        v.isBlocked = isBlocked
        v.action = action
    }

    static func dismantleNSView(_ v: TapView, coordinator: ()) { v.stop() }

    final class TapView: NSView {
        var isBlocked: () -> Bool = { false }
        var action: () -> Void = {}
        private var monitor: Any?
        private var downAt: TimeInterval?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] e in
                self?.handle(e)
                return e
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ e: NSEvent) {
            guard e.window === window else { downAt = nil; return }
            guard e.type == .flagsChanged else { downAt = nil; return }
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            if flags == .shift {
                downAt = e.timestamp
            } else if flags.isEmpty, let t = downAt {
                downAt = nil
                guard e.timestamp - t < 0.4, !isBlocked(), !textInputFocused() else { return }
                action()
            } else {
                downAt = nil
            }
        }

        private func textInputFocused() -> Bool {
            guard let r = window?.firstResponder else { return false }
            if let tv = r as? NSTextView { return tv.isEditable || tv.isFieldEditor }
            return r is NSTextField
        }
    }
}
