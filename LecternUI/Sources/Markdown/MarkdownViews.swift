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
                    FloatingOutline(
                        entries: model.tocEntries.map { FloatingOutlineEntry(id: $0.slug, title: $0.title, isMajor: $0.level <= 2, hits: $0.hits) },
                        active: model.activeHeading, label: String(localized: "Table of Contents")) { model.go(to: $0) }
                }
            }
            .background {
                if !model.shell.isPreview {
                    ShiftTapDetector(isBlocked: { model.renderer.pageInputFocused }) { model.toggleContentMode() }
                }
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
                label: String(localized: "Dialect: \(model.dialect == .auto ? String(localized: "Auto") : model.dialect.displayName)"),
                help: model.dialectNote,
                choices: MarkdownDialect.allCases.map { ($0, $0 == .auto ? String(localized: "Auto") : $0.displayName, model.dialectSubtitle($0)) },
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

