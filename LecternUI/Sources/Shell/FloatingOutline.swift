import SwiftUI

/// One line of the floating outline: a Markdown heading or a JSON / XML container.
public struct FloatingOutlineEntry<ID: Hashable>: Identifiable {
    public let id: ID
    public let title: String
    /// True for the top level (bold, no indent).
    public let isMajor: Bool
    public let hits: Int

    public init(id: ID, title: String, isMajor: Bool, hits: Int) {
        self.id = id
        self.title = title
        self.isMajor = isMajor
        self.hits = hits
    }
}

/// Notion-like outline: thin dashes at the right edge that open into a glass panel on hover.
public struct FloatingOutline<ID: Hashable>: View {
    let entries: [FloatingOutlineEntry<ID>]
    let active: ID?
    let label: String
    let go: (ID) -> Void
    @State private var hover = false
    @State private var height: CGFloat = 600

    /// Width the outline takes at the trailing edge when closed, including its margin.
    public static var railWidth: CGFloat { 44 }

    public init(entries: [FloatingOutlineEntry<ID>], active: ID?, label: String, go: @escaping (ID) -> Void) {
        self.entries = entries
        self.active = active
        self.label = label
        self.go = go
    }

    public var body: some View {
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
        .padding(.trailing, 10)
    }

    private var maxPanelHeight: CGFloat { max(160, height / 3) }

    private var rail: some View {
        let step: CGFloat = min(8, max(3, (height * 0.5) / CGFloat(max(1, entries.count))))
        return VStack(alignment: .trailing, spacing: 0) {
            ForEach(entries) { e in
                Capsule()
                    .fill(e.hits > 0 ? Palette.color("SearchCurrent") : (e.id == active ? Color.primary : Color.secondary.opacity(0.45)))
                    .frame(width: e.isMajor ? 18 : 11, height: 2.5)
                    .frame(height: step)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
    }

    private var panel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(entries) { e in
                        Button { go(e.id) } label: {
                            HStack(spacing: 6) {
                                Text(e.title)
                                    .font(.callout.weight(e.id == active ? .semibold : e.isMajor ? .medium : .regular))
                                    .foregroundStyle(e.id == active ? Color.accentColor : (e.isMajor ? Color.primary : Color.secondary))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if e.hits > 0 {
                                    Text("\(e.hits)")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(Palette.color("SearchCurrent"))
                                }
                            }
                            .padding(.leading, e.isMajor ? 0 : 14)
                        }
                        .buttonStyle(OutlineRowStyle())
                        .id(e.id)
                    }
                }
                // Rows inset from the rounded edge like menu items, text concentric with the corners.
                .padding(6)
            }
            .frame(width: 260)
            .frame(maxHeight: maxPanelHeight)
            .fixedSize(horizontal: false, vertical: true)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .onAppear { if let active { proxy.scrollTo(active, anchor: .center) } }
        }
    }
}

/// A menu-like row: rounded highlight on hover and while pressed.
private struct OutlineRowStyle: ButtonStyle {
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : hover ? 0.07 : 0))
            }
            .onHover { hover = $0 }
    }
}
