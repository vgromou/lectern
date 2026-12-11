import SwiftUI
import AVKit

/// Inspector: details of the selected node by value type. Every row copies on click.
struct JSONInspector: View {
    let model: JSONFormat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }

    @ViewBuilder private var content: some View {
        if let doc = model.doc, doc.isParsed {
            if model.selection.count > 1 {
                Text(String(localized: "\(model.selection.count) nodes")).font(.headline)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.selection.sorted().prefix(50), id: \.self) { id in
                        Button(model.pathString(id)) { model.select(id) }
                            .buttonStyle(.link)
                            .font(.callout.monospaced())
                            .lineLimit(1)
                    }
                }
            } else if let id = model.focus, id < doc.nodeCount {
                NodeDetails(model: model, doc: doc, id: id)
            } else {
                Text(String(localized: "Nothing selected")).foregroundStyle(.secondary)
            }
        }
    }
}

private struct NodeDetails: View {
    let model: JSONFormat
    let doc: JSONDocument
    let id: Int

    var title: String {
        switch doc.segment(id) {
        case .key(let k): k
        case .index(let i): "[\(i)]"
        case nil: model.shell.fileName
        }
    }

    var typeName: String {
        switch doc.kind(id) {
        case .object: String(localized: "Object")
        case .array: String(localized: "Array")
        case .string: String(localized: "String")
        case .number: String(localized: "Number")
        case .bool: String(localized: "Boolean")
        case .null: "null"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).lineLimit(2)
                Text(typeName).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    let oneLine = NSEvent.modifierFlags.contains(.option)
                    if doc.isContainer(id) {
                        model.shell.copy(JSONFormatter.format(doc, node: id, minified: oneLine))
                    } else {
                        model.copyValue(id)
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help(doc.isContainer(id) ? String(localized: "Copy as JSON (⌥ — on one line)") : String(localized: "Copy Value"))
            }
            Text(model.pathString(id)).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
        let a = model.analysis(id)
        switch doc.kind(id) {
        case .object, .array: container
        case .number: number
        case .string: string(a)
        default: EmptyView()
        }
        if let d = a.date { dateRows(d) }
    }

    // MARK: Cards

    @ViewBuilder private var container: some View {
        let n = doc.childCount(id)
        let size = JSONFormatter.oneLineSize(doc, id)
        InfoRows(model: model, rows: [
            (doc.kind(id) == .object ? String(localized: "Keys") : String(localized: "Items"), Formatting.count(n)),
            (String(localized: "Depth"), Formatting.count(depth())),
            (String(localized: "On one line"), Formatting.fileSize(size)),
            (String(localized: "Line in file"), Formatting.count(doc.line(id))),
        ] + composition())
        if model.isTableable(id) {
            Button(model.tables.contains(id) ? String(localized: "Show as Tree") : String(localized: "Show as Table")) {
                if model.tables.contains(id) { model.tables.remove(id) } else { model.tables.insert(id); model.setExpanded(id, true) }
            }
        }
    }

    private func depth() -> Int {
        var maxDepth = 0
        let base = doc.depth(id)
        let end = id + doc.subtreeSize(id)
        for x in id..<end { maxDepth = max(maxDepth, doc.depth(x) - base) }
        return maxDepth
    }

    private func composition() -> [(String, String)] {
        guard doc.kind(id) == .array else { return [] }
        var counts: [JSONKind: Int] = [:]
        for k in doc.children(id) { counts[doc.kind(k), default: 0] += 1 }
        let order: [JSONKind] = [.object, .array, .string, .number, .bool, .null]
        let text = counts.sorted { $0.value != $1.value ? $0.value > $1.value : order.firstIndex(of: $0.key)! < order.firstIndex(of: $1.key)! }.map { kind, n -> String in
            switch kind {
            case .object: String(localized: "\(n) objects")
            case .array: String(localized: "\(n) arrays")
            case .string: String(localized: "\(n) strings")
            case .number: String(localized: "\(n) numbers")
            case .bool: String(localized: "\(n) booleans")
            case .null: "\(n) null"
            }
        }.joined(separator: ", ")
        return [(String(localized: "Contents"), text)]
    }

    @ViewBuilder private var number: some View {
        let raw = doc.rawValue(id)
        InfoRows(model: model, rows: [
            (String(localized: "As in file"), raw),
            (String(localized: "As double"), NumberText.asDouble(raw)),
        ])
        if doc.isUnsafeInteger(id) {
            Label(String(localized: "Above 2⁵³: a plain JSON.parse would round this number."), systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder private func string(_ a: ValueAnalysis) -> some View {
        let value = doc.stringValue(id)
        if let c = a.color {
            let hsl = c.hsl
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.sRGB, red: Double(c.red) / 255, green: Double(c.green) / 255, blue: Double(c.blue) / 255, opacity: c.alpha))
                .frame(height: 64)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            InfoRows(model: model, rows: [
                ("HEX", String(format: "#%02X%02X%02X", c.red, c.green, c.blue)),
                ("RGB", "\(c.red), \(c.green), \(c.blue)" + (c.alpha < 1 ? ", \(c.alpha.formatted(.number.precision(.fractionLength(0...2))))" : "")),
                ("HSL", "\(hsl.h)°, \(hsl.s)%, \(hsl.l)%"),
            ])
        }
        if let url = a.url {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(String(url.host()?.first.map(String.init) ?? "?").uppercased())
                        .font(.title3.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(.tint.opacity(0.15), in: .rect(cornerRadius: 8))
                    VStack(alignment: .leading) {
                        Text(url.host() ?? "").font(.callout.weight(.semibold))
                        Text(url.path()).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Link(String(localized: "Open in Browser"), destination: url)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        }
        if let m = a.media {
            if let file = model.localFile(value) {
                MediaCard(kind: m, url: file, model: model)
            } else {
                Label(String(localized: "File not found next to the document"), systemImage: "questionmark.square.dashed")
                    .foregroundStyle(.secondary)
            }
        }
        if a.embeddedJSON {
            let inner = JSONParser.parse(value, choice: .json)
            let pretty = JSONFormatter.formatDocument(inner)
            HStack {
                Text(String(localized: "JSON in string")).font(.subheadline.weight(.semibold))
                Spacer()
                Button(String(localized: "Copy")) { model.shell.copy(pretty) }.controlSize(.small)
            }
            Text(highlighted(pretty))
                .font(.system(size: model.shell.fontSize - 1, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.color("CodeBackground"), in: .rect(cornerRadius: 8))
        }
        if a.isEmpty {
            InfoRows(model: model, rows: [(String(localized: "Length"), String(localized: "\(value.count) characters"))])
        }
    }

    private func highlighted(_ text: String) -> AttributedString {
        var s = AttributedString(text)
        let ns = text as NSString
        for t in JSONLexer.tokens(text) {
            guard let c = Palette.foreground(t.kind), let r = Range(t.range, in: text), let ar = Range(r, in: s) else { continue }
            _ = ns
            s[ar].foregroundColor = Color(nsColor: c)
        }
        return s
    }

    @ViewBuilder private func dateRows(_ d: DateInfo) -> some View {
        let original: String = {
            if d.source == .unixSeconds || d.source == .unixMilliseconds {
                return doc.rawValue(id) + " · Unix"
            }
            if d.source == .dateOnly { return Formatting.dayOnly(d.date) }
            if let off = d.fileOffsetMinutes, let tz = TimeZone(secondsFromGMT: off * 60) {
                return Formatting.longDate(d.date, zone: tz) + " " + DateInfo.offsetLabel(off)
            }
            return doc.stringValue(id) + " · " + String(localized: "time zone not specified")
        }()
        InfoRows(model: model, rows: [
            (String(localized: "Original"), original),
            (String(localized: "Local"), Formatting.longDate(d.date, zone: .current) + " " + Formatting.localZoneName(for: d.date) + "\n" + Formatting.relative(d.date)),
        ])
    }
}

/// Label/value rows; clicking a row copies its value.
private struct InfoRows: View {
    let model: JSONFormat
    let rows: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                Button {
                    model.shell.copy(row.1)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.0).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                        Text(row.1).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    }
                    .font(.callout)
                    .padding(.vertical, 5)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Click to copy"))
                if i < rows.count - 1 { Divider() }
            }
        }
    }
}

/// Local image or video next to the document.
private struct MediaCard: View {
    let kind: MediaKind
    let url: URL
    let model: JSONFormat
    @State private var info = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch kind {
            case .image:
                if let img = NSImage(contentsOf: url) {
                    Button { model.previewURL = url } label: {
                        Image(nsImage: img).resizable().scaledToFit().frame(maxHeight: 180).clipShape(.rect(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Preview (Space)"))
                    Text(sizeText(img)).font(.caption).foregroundStyle(.secondary)
                }
            case .video:
                VideoPlayer(player: AVPlayer(url: url))
                    .frame(height: 160)
                    .clipShape(.rect(cornerRadius: 8))
                Text(info).font(.caption).foregroundStyle(.secondary)
                    .task {
                        let asset = AVURLAsset(url: url)
                        if let d = try? await asset.load(.duration) {
                            info = Duration.seconds(d.seconds).formatted(.time(pattern: .minuteSecond))
                        }
                    }
            }
        }
    }

    func sizeText(_ img: NSImage) -> String {
        guard let rep = img.representations.first else { return "" }
        return "\(rep.pixelsWide) × \(rep.pixelsHigh) px"
    }
}
