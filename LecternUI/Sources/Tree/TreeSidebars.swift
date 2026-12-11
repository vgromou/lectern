import SwiftUI

/// One container in the Structure sidebar.
public struct StructureEntry: Identifiable {
    public let id: Int
    public let depth: Int
    public let icon: String
    public let label: String
    public let sub: String?
    public let count: Int
}

/// What the shared sidebars need besides the outline.
@MainActor
protocol TreeSidebarModel: OutlineModel {
    var hits: [TreeHit] { get }
    var isParsedTree: Bool { get }
    var structureEntries: [StructureEntry] { get }
    var flatDocumentText: String { get }
    var keysScopeTitle: String { get }
    var pathQueryPrefix: Character { get }
    func hitCount(under node: Int) -> Int
    func pathString(_ id: Int) -> String
    func hitText(_ hit: TreeHit) -> String
    func runSearch()
    func stepMatch(_ delta: Int)
    func select(_ id: Int, reveal: Bool)
}

/// Structure: containers a few levels deep, with counts and search hit badges.
struct StructureSidebar<Model: TreeSidebarModel>: View {
    let model: Model

    var body: some View {
        let list = model.structureEntries
        List(selection: Binding<Int?>(get: { activeEntry(list) }, set: { if let id = $0 { model.setExpanded(id, true); model.select(id, reveal: true) } })) {
            Section(String(localized: "Structure")) {
                ForEach(list) { e in
                    HStack(spacing: 6) {
                        Text(e.icon).font(.caption.monospaced()).foregroundStyle(.secondary)
                        Text(e.label).lineLimit(1)
                        if let sub = e.sub { Text(sub).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer(minLength: 4)
                        let hits = model.hitCount(under: e.id)
                        if hits > 0 {
                            Text("\(hits)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 5)
                                .background(Palette.color("SearchMatch"), in: .capsule)
                                .foregroundStyle(.black)
                        } else {
                            Text("\(e.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, CGFloat(e.depth) * 14)
                    .tag(e.id)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if !model.isParsedTree {
                ContentUnavailableView(String(localized: "No Structure"), systemImage: "exclamationmark.triangle",
                                       description: Text(String(localized: "The file isn’t parsed. The error is shown in the window.")))
            } else if list.isEmpty {
                ContentUnavailableView(String(localized: "Flat Document"), systemImage: "list.bullet",
                                       description: Text(model.flatDocumentText))
            }
        }
    }

    /// The entry that holds the selected node (highlighted like the current section).
    private func activeEntry(_ list: [StructureEntry]) -> Int? {
        guard let f = model.focus else { return nil }
        let ids = Set(list.map(\.id))
        var cur: Int? = f
        var chain: [Int] = []
        while let c = cur { chain.append(c); cur = parentOf(c) }
        return chain.first { ids.contains($0) }
    }

    private func parentOf(_ id: Int) -> Int? { model.parentOfNode(id) }
}

/// Search results with scope switch and the "Only matches in tree" filter.
struct ResultsSidebar<Model: TreeSidebarModel>: View {
    let model: Model

    var body: some View {
        @Bindable var shell = model.shell
        VStack(alignment: .leading, spacing: 8) {
            Picker(String(localized: "Scope"), selection: $shell.searchScope) {
                Text(String(localized: "All")).tag(SearchScope.all)
                Text(model.keysScopeTitle).tag(SearchScope.keys)
                Text(String(localized: "Values")).tag(SearchScope.values)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: shell.searchScope) { model.runSearch() }
            Toggle(String(localized: "Only matches in tree"), isOn: $shell.filterOnly)
                .disabled(!shell.hasQuery || shell.contentMode != .structured)
                .onChange(of: shell.filterOnly) { model.runSearch() }
            List(selection: Binding<Int?>(get: { shell.matchIndex }, set: { if let i = $0 { shell.matchIndex = i; model.stepMatch(0) } })) {
                ForEach(Array(model.hits.prefix(1000).enumerated()), id: \.offset) { i, h in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.pathString(h.node)).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        snippet(h).lineLimit(1)
                    }
                    .tag(i)
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if model.hits.isEmpty {
                    Text(hint).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 10)
    }

    var hint: String {
        let q = model.shell.query.trimmingCharacters(in: .whitespaces)
        if let c = q.first, c == model.pathQueryPrefix { return String(localized: "This is a path. Press Return in the search field to go there.") }
        if model.shell.hasQuery { return String(localized: "No matches") }
        return String(localized: "Search with the field in the toolbar. Matches in names and values appear here with their paths.")
    }

    func snippet(_ h: TreeHit) -> Text {
        let text = model.hitText(h)
        let ns = text as NSString
        guard NSMaxRange(h.range) <= ns.length else { return Text(text) }
        let start = max(0, h.range.location - 24)
        let pre = (start > 0 ? "…" : "") + ns.substring(with: NSRange(location: start, length: h.range.location - start))
        var a = AttributedString(pre)
        var b = AttributedString(ns.substring(with: h.range))
        b.backgroundColor = Palette.color("SearchMatch")
        b.foregroundColor = .black
        a.append(b)
        a.append(AttributedString(ns.substring(from: NSMaxRange(h.range))))
        return Text(a).font(.callout.monospaced())
    }
}
