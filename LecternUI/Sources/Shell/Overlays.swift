import SwiftUI

/// A floating glass capsule (Liquid Glass via the official API).
public struct GlassCapsule<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        HStack(spacing: 6) { content }
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .glassEffect(.regular, in: .capsule)
    }
}

/// Icon-only button used inside glass capsules.
public struct CapsuleIconButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void
    public init(_ systemImage: String, help: String, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.help = help
        self.action = action
    }
    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 22, height: 22)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Error capsule under the toolbar (SPEC §3.8): icon, count, current error, next, Fix, extra actions, pencil.
struct ErrorCapsule: View {
    let issues: [ParseIssue]
    let index: Int
    let canFix: Bool
    let fixCount: Int
    let extraActions: [CopyMenuItem]
    let hasEdits: Bool
    let showIssue: (Int) -> Void
    let fix: () -> Void
    let undo: () -> Void
    let edit: () -> Void

    var body: some View {
        let issue = issues[min(index, issues.count - 1)]
        GlassCapsule {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.color("ErrorText"))
            Text(issues.count == 1 ? String(localized: "Error") : String(localized: "\(issues.count) errors"))
                .font(.callout.weight(.semibold))
                .foregroundStyle(Palette.color("ErrorText"))
            Button {
                showIssue(index)
            } label: {
                Text(String(localized: "Line \(issue.line): \(issue.localizedMessage)", comment: "Error capsule: line number and message"))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Show in Text"))
            .frame(maxWidth: 420, alignment: .leading)
            if issues.count > 1 {
                CapsuleIconButton("chevron.down", help: String(localized: "Next Error")) { showIssue(index + 1) }
            }
            if canFix {
                Button(String(localized: "Fix")) { fix() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
                    .help(String(localized: "Fix unambiguous errors · \(fixCount)"))
            }
            ForEach(extraActions) { a in
                Button(a.title, action: a.action).buttonStyle(.glass).controlSize(.small)
            }
            if hasEdits {
                CapsuleIconButton("arrow.uturn.backward", help: String(localized: "Undo Edits"), action: undo)
            }
            CapsuleIconButton("pencil", help: String(localized: "Edit Text"), action: edit)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Errors"))
    }
}

/// "Edited · not saved" capsule with Undo, Save, Save As.
struct DirtyCapsule: View {
    let title: String
    let details: String?
    let undo: () -> Void
    let save: () -> Void
    let saveAs: () -> Void

    var body: some View {
        GlassCapsule {
            (Text(title).fontWeight(.semibold) + Text(String(localized: " · not saved")).foregroundStyle(.secondary))
                .font(.callout)
                .help(details ?? "")
            CapsuleIconButton("arrow.uturn.backward", help: String(localized: "Undo"), action: undo)
            CapsuleIconButton("square.and.arrow.down", help: String(localized: "Save (⌘S)"), action: save)
            CapsuleIconButton("doc.badge.plus", help: String(localized: "Save As… (⇧⌘S)"), action: saveAs)
        }
    }
}

/// Toast / HUD at the bottom centre.
struct ToastView: View {
    let toast: Toast
    var body: some View {
        Text(toast.text)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .glassEffect(.regular, in: .capsule)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .accessibilityAddTraits(.isStaticText)
    }
}

/// Bottom-left "Format: JSONC (auto) ▾" capsule.
public struct FormatMenuCapsule<Choice: Hashable>: View {
    let label: String
    let note: String?
    let choices: [(Choice, String, String?)]
    let selection: Choice
    let disabled: Set<Choice>
    let help: String?
    let pick: (Choice) -> Void

    /// `note` heads the menu and should stay short (a menu line doesn't wrap); `help` is the capsule's tooltip.
    public init(label: String, note: String? = nil, help: String? = nil, choices: [(Choice, String, String?)], selection: Choice, disabled: Set<Choice> = [], pick: @escaping (Choice) -> Void) {
        self.label = label
        self.note = note
        self.help = help
        self.choices = choices
        self.selection = selection
        self.disabled = disabled
        self.pick = pick
    }

    public var body: some View {
        Menu {
            if let note { Section(note) {} }
            ForEach(choices, id: \.0) { choice in
                Toggle(isOn: Binding(get: { choice.0 == selection }, set: { _ in pick(choice.0) })) {
                    if let sub = choice.2 {
                        Text(choice.1)
                        Text(sub)
                    } else {
                        Text(choice.1)
                    }
                }
                .disabled(disabled.contains(choice.0))
            }
        } label: {
            Text(label).font(.callout)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        // Same height as the date switch and the path bar next to it.
        .controlSize(.large)
        .fixedSize()
        .help(help ?? "")
    }
}

/// "Local | Original" date switch: two segments on plain glass, like the other bottom capsules. The chosen one
/// is filled with the accent colour; the other shows a background only under the pointer.
public struct DateModeSwitch: View {
    @Binding var mode: DateDisplayMode
    @Namespace private var selection

    public init(mode: Binding<DateDisplayMode>) { self._mode = mode }

    public var body: some View {
        HStack(spacing: 2) {
            DateModeSegment(title: String(localized: "Local \(Formatting.localZoneName())", comment: "Date switch: local time zone"),
                            help: String(localized: "Times in this Mac’s time zone"),
                            isOn: mode == .local, selection: selection) { pick(.local) }
            DateModeSegment(title: String(localized: "Original"),
                            help: String(localized: "As written in the file, each date in its own time zone"),
                            isOn: mode == .original, selection: selection) { pick(.original) }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Time"))
    }

    /// The blue capsule slides to the chosen segment.
    private func pick(_ m: DateDisplayMode) {
        withAnimation(.snappy(duration: 0.25)) { mode = m }
    }
}

private struct DateModeSegment: View {
    let title: String
    let help: String
    let isOn: Bool
    let selection: Namespace.ID
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(isOn ? .medium : .regular))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .padding(.horizontal, 11)
                .frame(height: 22)
                .background {
                    if isOn {
                        Capsule().fill(Color.accentColor).matchedGeometryEffect(id: "selected", in: selection)
                    } else {
                        Capsule().fill(Color.primary.opacity(hover ? 0.08 : 0))
                    }
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One crumb of the bottom path bar.
public struct PathCrumb: Identifiable, Hashable {
    public var id: Int
    public var title: String
    public var help: String

    public init(id: Int, title: String, help: String = "") {
        self.id = id
        self.title = title
        self.help = help
    }
}

/// Bottom path bar: "Path  data › [0] › customer", copy button and a path-format menu.
public struct PathBar<Format: Hashable>: View {
    /// The crumbs, leaving out the first `dropping` ones behind an ellipsis when the bar is too narrow.
    private func crumbRow(dropping: Int) -> some View {
        HStack(spacing: 2) {
            if let prefix { Text(prefix).foregroundStyle(.secondary) }
            if crumbs.isEmpty && prefix == nil {
                Text(String(localized: "whole document")).foregroundStyle(.secondary)
            }
            if dropping > 0 { Text("…").foregroundStyle(.secondary) }
            ForEach(Array(crumbs.enumerated()).dropFirst(dropping), id: \.element.id) { i, c in
                if i > dropping || (dropping > 0 && i == dropping) { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary) }
                Button(c.title) { select(c.id) }
                    .buttonStyle(.borderless)
                    .help(c.help)
            }
        }
        .font(.callout.monospaced())
        .lineLimit(1)
        .fixedSize()
    }

    let crumbs: [PathCrumb]
    let prefix: String?
    let formats: [(Format, String, String)]
    let selected: Format
    let select: (Int) -> Void
    let copy: () -> Void
    let pickFormat: (Format) -> Void

    public init(crumbs: [PathCrumb], prefix: String? = nil, formats: [(Format, String, String)], selected: Format,
                select: @escaping (Int) -> Void, copy: @escaping () -> Void, pickFormat: @escaping (Format) -> Void) {
        self.crumbs = crumbs
        self.prefix = prefix
        self.formats = formats
        self.selected = selected
        self.select = select
        self.copy = copy
        self.pickFormat = pickFormat
    }

    public var body: some View {
        GlassCapsule {
            // Narrow windows drop the leading crumbs first, then the "Path" label, instead of squashing the text.
            ViewThatFits(in: .horizontal) {
                ForEach(0..<max(1, crumbs.count), id: \.self) { drop in
                    HStack(spacing: 6) {
                        Text(String(localized: "Path")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                        crumbRow(dropping: drop)
                    }
                }
                crumbRow(dropping: max(0, crumbs.count - 1))
            }
            CapsuleIconButton("doc.on.doc", help: String(localized: "Copy Path"), action: copy)
            Menu {
                Section(String(localized: "Path Format for Copying")) {
                    ForEach(formats, id: \.0) { f in
                        Toggle(isOn: Binding(get: { f.0 == selected }, set: { _ in pickFormat(f.0) })) {
                            Text(f.1)
                            Text(f.2)
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .help(String(localized: "Path Format"))
        }
    }
}
