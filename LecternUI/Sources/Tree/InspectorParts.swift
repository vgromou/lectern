import SwiftUI
import AVKit

/// Label/value rows; clicking a row copies its value.
struct InfoRows: View {
    let shell: ShellState
    let rows: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                Button {
                    shell.copy(row.1)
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

/// Original and local time of a date value.
struct DateRows: View {
    let date: DateInfo
    /// The value as written in the file.
    let raw: String
    let shell: ShellState

    var body: some View {
        let d = date
        let original: String = {
            if d.source == .unixSeconds || d.source == .unixMilliseconds { return raw + " · Unix" }
            if d.source == .dateOnly { return Formatting.dayOnly(d.date) }
            if let off = d.fileOffsetMinutes, let tz = TimeZone(secondsFromGMT: off * 60) {
                return Formatting.longDate(d.date, zone: tz) + " " + DateInfo.offsetLabel(off)
            }
            return raw + " · " + String(localized: "time zone not specified")
        }()
        InfoRows(shell: shell, rows: [
            (String(localized: "Original"), original),
            (String(localized: "Local"), Formatting.longDate(d.date, zone: .current) + " " + Formatting.localZoneName(for: d.date) + "\n" + Formatting.relative(d.date)),
        ])
    }
}

/// Cards for what a text value turned out to be: colour, link, local media, JSON in a string, or plain text.
struct ValueCards: View {
    let analysis: ValueAnalysis
    let text: String
    let shell: ShellState
    let localFile: (String) -> URL?
    let preview: (URL) -> Void

    var body: some View {
        let a = analysis
        let value = text
        if let c = a.color {
            let hsl = c.hsl
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.sRGB, red: Double(c.red) / 255, green: Double(c.green) / 255, blue: Double(c.blue) / 255, opacity: c.alpha))
                .frame(height: 64)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            InfoRows(shell: shell, rows: [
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
            if let file = localFile(value) {
                MediaCard(kind: m, url: file, preview: preview)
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
                Button(String(localized: "Copy")) { shell.copy(pretty) }.controlSize(.small)
            }
            Text(highlighted(pretty))
                .font(.system(size: shell.fontSize - 1, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.color("CodeBackground"), in: .rect(cornerRadius: 8))
        }
        if a.isEmpty {
            InfoRows(shell: shell, rows: [(String(localized: "Length"), String(localized: "\(value.count) characters"))])
        }
    }

    private func highlighted(_ text: String) -> AttributedString {
        var s = AttributedString(text)
        for t in JSONLexer.tokens(text) {
            guard let c = Palette.foreground(t.kind), let r = Range(t.range, in: text), let ar = Range(r, in: s) else { continue }
            s[ar].foregroundColor = Color(nsColor: c)
        }
        return s
    }
}

/// Local image or video next to the document.
struct MediaCard: View {
    let kind: MediaKind
    let url: URL
    let preview: (URL) -> Void
    @State private var info = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch kind {
            case .image:
                if let img = NSImage(contentsOf: url) {
                    Button { preview(url) } label: {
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
