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

    public init(mode: Binding<DateDisplayMode>) { self._mode = mode }

    /// The system segmented control, so the selection slides and stretches like the toolbar's view switch.
    public var body: some View {
        Picker(String(localized: "Time"), selection: $mode) {
            Text(String(localized: "Local \(Formatting.localZoneName())", comment: "Date switch: local time zone"))
                .help(String(localized: "Times in this Mac’s time zone"))
                .tag(DateDisplayMode.local)
            Text(String(localized: "Original"))
                .help(String(localized: "As written in the file, each date in its own time zone"))
                .tag(DateDisplayMode.original)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .padding(3)
        .glassEffect(.regular, in: .capsule)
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
/// The path bar's row: the "Path" label, a lead (prefix), an ellipsis, then the crumbs. Leading crumbs give way
/// to the ellipsis when the row is too narrow, then the label goes. Hidden parts are placed out of sight.
private struct CrumbsLayout: Layout {
    private static let labelGap: CGFloat = 6
    private static let gap: CGFloat = 2

    /// The subviews shown, in order, for a row of `width`.
    private func visible(_ sizes: [CGSize], width: CGFloat?) -> [Int] {
        guard sizes.count >= 3 else { return Array(sizes.indices) }
        let crumbs = sizes.count - 3
        func parts(label: Bool, drop: Int) -> [Int] {
            var out: [Int] = label ? [0] : []
            if sizes[1].width > 0 { out.append(1) }
            if drop > 0 { out.append(2) }
            out += (3 + drop..<sizes.count).map { $0 }
            return out
        }
        let available = width ?? .infinity
        for drop in 0..<max(1, crumbs) {
            let p = parts(label: true, drop: drop)
            if rowWidth(p, sizes) <= available { return p }
        }
        return parts(label: false, drop: max(0, crumbs - 1))
    }

    private func rowWidth(_ parts: [Int], _ sizes: [CGSize]) -> CGFloat {
        var w: CGFloat = 0
        for (n, i) in parts.enumerated() {
            if n > 0 { w += parts[n - 1] == 0 ? Self.labelGap : Self.gap }
            w += sizes[i].width
        }
        return w
    }

    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func updateCache(_ cache: inout [CGSize], subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        let sizes = cache
        let parts = visible(sizes, width: proposal.width)
        return CGSize(width: rowWidth(parts, sizes), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        let sizes = cache
        let parts = visible(sizes, width: bounds.width)
        let shown = Set(parts)
        var x = bounds.minX
        for (n, i) in parts.enumerated() {
            if n > 0 { x += parts[n - 1] == 0 ? Self.labelGap : Self.gap }
            subviews[i].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(sizes[i]))
            x += sizes[i].width
        }
        for i in subviews.indices where !shown.contains(i) {
            subviews[i].place(at: CGPoint(x: bounds.minX - 100_000, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        }
    }
}

public struct PathBar<Format: Hashable>: View {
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
            // One layout that measures each crumb once: a ViewThatFits with a candidate per crumb built the row
            // again for every candidate, which made each click take tens of milliseconds.
            CrumbsLayout {
                Text(String(localized: "Path")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                HStack(spacing: 2) {
                    if let prefix { Text(prefix).foregroundStyle(.secondary) }
                    if crumbs.isEmpty && prefix == nil {
                        Text(String(localized: "whole document")).foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
                HStack(spacing: 2) {
                    Text(verbatim: "…").foregroundStyle(.secondary)
                    Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary)
                }
                .fixedSize()
                ForEach(Array(crumbs.enumerated()), id: \.element.id) { i, c in
                    HStack(spacing: 2) {
                        if i > 0 { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary) }
                        Button(c.title) { select(c.id) }
                            .buttonStyle(.borderless)
                            .help(c.help)
                    }
                    .fixedSize()
                }
            }
            .font(.callout.monospaced())
            .lineLimit(1)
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
