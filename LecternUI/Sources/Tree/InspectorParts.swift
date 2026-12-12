import SwiftUI
import AVKit

/// The inspector column: a small "Inspector" heading with a close button, then the details, as on the board.
struct InspectorPanel<Content: View>: View {
    let shell: ShellState
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(String(localized: "Inspector"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        withAnimation { shell.inspectorShown = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(HoverCircleButtonStyle())
                    .foregroundStyle(.secondary)
                    .help(String(localized: "Hide Inspector"))
                    .accessibilityLabel(String(localized: "Hide Inspector"))
                }
                content
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
}

/// Title, type badge, copy button and path of the inspected node.
struct InspectorHeader: View {
    let title: String
    let type: String
    let path: String
    let copyHelp: String
    let copy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(title)
                if !type.isEmpty {
                    Text(type)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: .capsule)
                        .fixedSize()
                }
                Spacer(minLength: 0)
                Button(action: copy) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(HoverCircleButtonStyle())
                .foregroundStyle(.secondary)
                .help(copyHelp)
                .accessibilityLabel(copyHelp)
            }
            if !path.isEmpty {
                Text(path)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Paths of a multiple selection; clicking one selects that node.
struct InspectorPathList: View {
    let title: String
    let paths: [(id: Int, path: String)]
    let select: (Int) -> Void

    var body: some View {
        Text(title).font(.system(size: 17, weight: .bold))
        VStack(alignment: .leading, spacing: 1) {
            ForEach(paths, id: \.id) { p in
                Button { select(p.id) } label: {
                    Text(p.path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 8)
                        .contentShape(.rect)
                }
                .buttonStyle(HoverRowButtonStyle(cornerRadius: 6))
            }
        }
    }
}

/// A full-width capsule button ("Show as Table").
struct InspectorWideButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.regular)
    }
}

/// Label/value rows in a card, the label above the value; clicking a row copies its value.
struct InfoRows: View {
    let shell: ShellState
    let rows: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                Button {
                    shell.copy(row.1)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.0)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(row.1)
                            .font(.system(size: 12.5))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .contentShape(.rect)
                }
                .buttonStyle(HoverRowButtonStyle(cornerRadius: 0))
                .help(String(localized: "Click to copy"))
                if i < rows.count - 1 { Divider() }
            }
        }
        .inspectorCard()
    }
}

extension View {
    /// The board's card: text background, 10 pt corners, hairline edge.
    func inspectorCard() -> some View {
        self
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(.rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

/// Plain button that tints its background while the pointer is over it (inspector rows and path lists).
struct HoverRowButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HoverBackground(cornerRadius: cornerRadius, pressed: configuration.isPressed) { configuration.label }
    }
}

/// Round icon button with a hover and pressed background.
struct HoverCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverBackground(cornerRadius: 100, pressed: configuration.isPressed) { configuration.label }
    }
}

private struct HoverBackground<Label: View>: View {
    let cornerRadius: CGFloat
    let pressed: Bool
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        label
            .background {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.primary.opacity(pressed ? 0.16 : hovering ? 0.08 : 0))
            }
            .contentShape(.rect(cornerRadius: cornerRadius))
            .onHover { hovering = $0 }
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
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.sRGB, red: Double(c.red) / 255, green: Double(c.green) / 255, blue: Double(c.blue) / 255, opacity: c.alpha))
                .frame(height: 64)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.2), lineWidth: 0.5))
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
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.tint, in: .rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(url.host() ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(url.path()).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Button(String(localized: "Open in Browser")) { NSWorkspace.shared.open(url) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .inspectorCard()
        }
        if let m = a.media {
            if let file = localFile(value) {
                MediaCard(kind: m, url: file, preview: preview)
            } else {
                Text(String(localized: "File not found next to the document"))
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: .rect(cornerRadius: 10))
            }
        }
        if a.embeddedJSON {
            let inner = JSONParser.parse(value, choice: .json)
            let pretty = JSONFormatter.formatDocument(inner)
            HStack {
                Text(String(localized: "JSON in string")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(String(localized: "Copy")) { shell.copy(pretty) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
            Text(highlighted(pretty))
                .font(.system(size: 11.5, design: .monospaced))
                .lineSpacing(3)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .inspectorCard()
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
                        Image(nsImage: img).resizable().scaledToFit().frame(maxHeight: 220).clipShape(.rect(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Preview (Space)"))
                    Text(sizeText(img)).font(.caption).foregroundStyle(.secondary)
                }
            case .video:
                VideoPlayer(player: AVPlayer(url: url))
                    .frame(height: 160)
                    .clipShape(.rect(cornerRadius: 10))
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
