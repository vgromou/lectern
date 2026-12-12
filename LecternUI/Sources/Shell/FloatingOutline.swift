import SwiftUI

/// One line of the floating outline: a Markdown heading or a JSON / XML container.
public struct FloatingOutlineEntry<ID: Hashable>: Identifiable {
    public let id: ID
    public let title: String
    /// A secondary label after the title, such as an array item's name.
    public let detail: String?
    /// True for the top level (bold, no indent).
    public let isMajor: Bool
    public let hits: Int

    public init(id: ID, title: String, detail: String? = nil, isMajor: Bool, hits: Int) {
        self.id = id
        self.title = title
        self.detail = detail?.isEmpty == true ? nil : detail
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
                let list = ticks
                let step = tickStep(list.count)
                ZStack(alignment: .trailing) {
                    if hover {
                        panel(railHeight: CGFloat(list.count) * step + 20)
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                    } else {
                        rail(list, step: step)
                    }
                }
                .onHover { inside in withAnimation(.snappy(duration: 0.2)) { hover = inside } }
            }
        }
        .frame(maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .padding(.trailing, 10)
    }

    /// Height of one dash: up to 8 points, so that the dashes take about half the height.
    private func tickStep(_ count: Int) -> CGFloat {
        min(8, max(4, (height * 0.5) / CGFloat(max(1, count))))
    }

    /// One dash of the rail: the entries from `start` up to the next dash.
    private struct Tick: Identifiable {
        let id: Int
        let isMajor: Bool
        let isActive: Bool
        let hasHits: Bool
    }

    /// Dashes that fit in about half the height: every entry, else the top level only, else an even sample of it.
    private var ticks: [Tick] {
        let fit = max(8, Int(height * 0.5 / 4))
        var starts = Array(entries.indices)
        if starts.count > fit { starts = starts.filter { entries[$0].isMajor } }
        if starts.count > fit {
            let stride = Double(starts.count) / Double(fit)
            starts = (0..<fit).map { starts[Int(Double($0) * stride)] }
        }
        let activeIndex = active.flatMap { a in entries.firstIndex { $0.id == a } }
        return starts.enumerated().map { n, start in
            let end = n + 1 < starts.count ? starts[n + 1] : entries.count
            let range = start..<max(end, start + 1)
            return Tick(id: start, isMajor: entries[start].isMajor,
                        isActive: activeIndex.map { range.contains($0) } ?? false,
                        hasHits: range.contains { entries[$0].hits > 0 })
        }
    }

    private func rail(_ list: [Tick], step: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(list) { t in
                Capsule()
                    .fill(t.hasHits ? Palette.color("SearchCurrent") : (t.isActive ? Color.primary : Color.secondary.opacity(0.45)))
                    .frame(width: t.isMajor ? 18 : 11, height: 2.5)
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

    /// The open outline, as tall as the dashes it replaces (a short list is as tall as its rows). A long list is
    /// lazy: building a row for each of thousands of entries made the panel lag on every hover.
    private func panel(railHeight: CGFloat) -> some View {
        let long = entries.count > 40
        let panelHeight = max(railHeight, 160)
        return ScrollViewReader { proxy in
            ScrollView {
                if long {
                    LazyVStack(alignment: .leading, spacing: 0) { rows }
                } else {
                    VStack(alignment: .leading, spacing: 0) { rows }
                }
            }
            // Rows inset from the rounded edge like menu items, text concentric with the corners; rows that
            // scroll past the edge fade out instead of being cut.
            .contentMargins(.horizontal, 6, for: .scrollContent)
            .contentMargins(.vertical, 8, for: .scrollContent)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 10)
                }
            }
            .frame(width: 260)
            .frame(height: long ? panelHeight : nil)
            .frame(maxHeight: panelHeight)
            .fixedSize(horizontal: false, vertical: !long)
            .clipShape(.rect(cornerRadius: 16))
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .onAppear { if let active { proxy.scrollTo(active, anchor: .center) } }
        }
    }

    private var rows: some View {
        ForEach(entries) { e in
            Button { go(e.id) } label: {
                HStack(spacing: 6) {
                    Text(e.title)
                        .font(.callout.weight(e.id == active ? .semibold : e.isMajor ? .medium : .regular))
                        .foregroundStyle(e.id == active ? Color.accentColor : (e.isMajor ? Color.primary : Color.secondary))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let detail = e.detail {
                        Text(detail)
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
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
