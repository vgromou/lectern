import AppKit

/// One tree row: key, value (or collapsed preview), hint, swatch or thumbnail, and hover actions.
final class JSONRowCell: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("JSONRowCell")

    private let label = NSTextField(labelWithString: "")
    private let swatch = NSView()
    private let thumb = NSImageView()
    private let hint = NSButton()
    private let tableButton = NSButton()
    private let urlButton = NSButton()
    private let copyButton = NSButton()
    private let pathButton = NSButton()
    private let actions = NSStackView()
    private var nodeID = 0
    private weak var model: JSONFormat?
    private var url: URL?
    private var hintToggles = false
    private var mediaURL: URL?
    private var hovering = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuseID
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textField = label

        swatch.wantsLayer = true
        swatch.layer?.cornerRadius = 3
        swatch.layer?.borderWidth = 0.5
        swatch.layer?.borderColor = NSColor.separatorColor.cgColor
        swatch.translatesAutoresizingMaskIntoConstraints = false
        swatch.widthAnchor.constraint(equalToConstant: 12).isActive = true
        swatch.heightAnchor.constraint(equalToConstant: 12).isActive = true

        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 3
        thumb.layer?.masksToBounds = true
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.widthAnchor.constraint(equalToConstant: 18).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 18).isActive = true

        hint.isBordered = false
        hint.setButtonType(.momentaryChange)
        hint.target = self
        hint.action = #selector(hintClicked)
        hint.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        func iconButton(_ b: NSButton, _ symbol: String?, _ title: String?, _ tip: String, _ sel: Selector) {
            b.isBordered = false
            b.bezelStyle = .accessoryBarAction
            if let symbol { b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) }
            if let title { b.title = title; b.font = .monospacedSystemFont(ofSize: 11, weight: .semibold) }
            b.imagePosition = title == nil ? .imageOnly : .imageLeading
            b.contentTintColor = .secondaryLabelColor
            b.toolTip = tip
            b.target = self
            b.action = sel
            b.setAccessibilityLabel(tip)
        }
        iconButton(tableButton, "tablecells", String(localized: "Table"), String(localized: "Show the array of objects as a table"), #selector(tableClicked))
        tableButton.font = .systemFont(ofSize: 11, weight: .medium)
        iconButton(urlButton, "arrow.up.right.square", nil, String(localized: "Open Link in Browser"), #selector(urlClicked))
        iconButton(copyButton, "doc.on.doc", nil, String(localized: "Copy Value"), #selector(copyClicked))
        iconButton(pathButton, nil, "$.", String(localized: "Copy Path"), #selector(pathClicked))

        actions.orientation = .horizontal
        actions.spacing = 2
        actions.setViews([tableButton, urlButton, copyButton, pathButton], in: .leading)
        actions.setContentHuggingPriority(.required, for: .horizontal)

        let stack = NSStackView(views: [label, swatch, thumb, hint, NSView(), actions])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { if let model { configure(model: model, id: nodeID, coordinator: nil) } }
    }

    func setHover(_ on: Bool) {
        hovering = on
        actions.isHidden = !on
    }

    @MainActor
    func configure(model: JSONFormat, id: Int, coordinator: JSONTreeView.Coordinator?) {
        self.model = model
        nodeID = id
        guard let doc = model.doc, id < doc.nodeCount else { return }
        let emphasized = backgroundStyle == .emphasized
        let size = model.shell.fontSize
        let mono = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let monoBold = NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
        func color(_ c: NSColor) -> NSColor { emphasized ? .alternateSelectedControlTextColor : c }
        let s = NSMutableAttributedString()
        let hits = model.hits(for: id)
        let current = model.currentHit

        func append(_ text: String, _ c: NSColor, font: NSFont = mono, field: SearchField? = nil, offset: Int = 0) {
            let start = s.length
            s.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color(c)]))
            guard let field else { return }
            for h in hits where h.field == field {
                let r = NSRange(location: start + offset + h.range.location, length: h.range.length)
                guard NSMaxRange(r) <= s.length else { continue }
                let isCurrent = current?.node == id && current?.field == field && current?.range == h.range
                s.addAttribute(.backgroundColor, value: isCurrent ? Palette.current : Palette.match, range: r)
                if !emphasized { s.addAttribute(.foregroundColor, value: NSColor.black, range: r) }
            }
        }

        let kind = doc.kind(id)
        if let p = doc.parent(id) {
            if doc.kind(p) == .object {
                append(doc.keyText(id), Palette.key, font: monoBold, field: .key)
            } else {
                append(doc.keyText(id), .secondaryLabelColor)
            }
            append(":  ", .tertiaryLabelColor)
        }

        var hintText = ""
        var hintTip = ""
        var hintColor = NSColor.secondaryLabelColor
        hintToggles = false
        url = nil
        mediaURL = nil
        swatch.isHidden = true
        thumb.isHidden = true
        var isURL = false

        switch kind {
        case .object, .array:
            let (o, c) = kind == .object ? ("{", "}") : ("[", "]")
            let n = doc.childCount(id)
            if n == 0 {
                append(o + c, .secondaryLabelColor)
            } else if !model.expanded.contains(id) {
                append(o + " " + JSONFormatter.preview(doc, id) + " " + c, .secondaryLabelColor)
            }
            if n > 0 { hintText = model.countText(id) }
            if model.hitCount(under: id) > 0 && !model.expanded.contains(id) {
                hintText += " · " + String(localized: "\(model.hitCount(under: id)) matches")
            }
        case .string:
            let v = doc.displayValue(id)
            append("\"", Palette.string)
            append(v, Palette.string, field: .value)
            append("\"", Palette.string)
            let a = model.analysis(id)
            if let d = a.date {
                hintText = Formatting.rowDate(d, mode: model.shell.dateMode)
                hintTip = dateTip(d)
                hintToggles = d.fileOffsetMinutes != nil || d.source == .unixSeconds || d.source == .unixMilliseconds
                hintColor = model.shell.dateMode == .local ? .controlAccentColor : .secondaryLabelColor
            }
            if a.embeddedJSON {
                let inner = JSONParser.parse(doc.stringValue(id), choice: .json)
                if let r = inner.root {
                    let n = inner.childCount(r)
                    hintText = String(localized: "JSON in string") + " · " + (inner.kind(r) == .object ? String(localized: "\(n) keys") : String(localized: "\(n) items"))
                }
            }
            if let c = a.color {
                swatch.isHidden = false
                swatch.layer?.backgroundColor = NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: c.alpha).cgColor
            }
            if let u = a.url { url = u; isURL = true }
            if let m = a.media {
                if let file = model.localFile(doc.stringValue(id)) {
                    mediaURL = file
                    if m == .image, let img = coordinator?.thumbnail(file) {
                        thumb.image = img
                        thumb.isHidden = false
                    } else if m == .video {
                        hintText = String(localized: "video · Space to preview")
                    }
                } else {
                    hintText = m == .image ? String(localized: "image not found next to the file") : String(localized: "video not found next to the file")
                }
            }
        case .number:
            append(doc.rawValue(id), Palette.number, field: .value)
            if doc.isUnsafeInteger(id) {
                hintText = String(localized: "above 2⁵³, shown exactly")
                hintTip = String(localized: "A plain JSON.parse would round it to \(NumberText.asDouble(doc.rawValue(id)))")
            }
            if let d = model.analysis(id).date {
                hintText = Formatting.rowDate(d, mode: model.shell.dateMode)
                hintTip = dateTip(d)
                hintToggles = true
                hintColor = model.shell.dateMode == .local ? .controlAccentColor : .secondaryLabelColor
            }
        case .bool, .null:
            append(doc.rawValue(id), Palette.literal, field: .value)
        }

        label.attributedStringValue = s
        label.toolTip = typeName(doc, id)
        hint.isHidden = hintText.isEmpty
        let hintFont = NSFont.systemFont(ofSize: max(10, size - 1.5))
        var attrs: [NSAttributedString.Key: Any] = [.font: hintFont, .foregroundColor: color(hintColor)]
        if hintToggles { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue }
        hint.attributedTitle = NSAttributedString(string: hintText, attributes: attrs)
        hint.toolTip = hintTip.isEmpty ? nil : hintTip
        hint.isEnabled = hintToggles

        tableButton.isHidden = !(model.isTableable(id) && model.expanded.contains(id))
        tableButton.state = model.tables.contains(id) ? .on : .off
        tableButton.contentTintColor = model.tables.contains(id) ? .controlAccentColor : .secondaryLabelColor
        urlButton.isHidden = !isURL
        pathButton.toolTip = String(localized: "Copy Path") + " " + model.pathString(id)
        for b in [tableButton, urlButton, copyButton, pathButton] where emphasized { b.contentTintColor = .alternateSelectedControlTextColor }
        actions.isHidden = !hovering
        setAccessibilityLabel(s.string + (hintText.isEmpty ? "" : ", " + hintText))
    }

    private func typeName(_ doc: JSONDocument, _ id: Int) -> String {
        switch doc.kind(id) {
        case .object: String(localized: "object")
        case .array: String(localized: "array")
        case .string: String(localized: "string, \(doc.stringValue(id).count) characters")
        case .number: String(localized: "number")
        case .bool: String(localized: "boolean")
        case .null: "null"
        }
    }

    private func dateTip(_ d: DateInfo) -> String {
        var parts: [String] = []
        if let off = d.fileOffsetMinutes, let tz = TimeZone(secondsFromGMT: off * 60) {
            parts.append(String(localized: "Original: \(Formatting.longDate(d.date, zone: tz)) \(DateInfo.offsetLabel(off))"))
        } else if d.source == .unixSeconds || d.source == .unixMilliseconds {
            parts.append(String(localized: "Original: Unix time"))
        } else {
            parts.append(String(localized: "Original: time zone not specified"))
        }
        parts.append(Formatting.relative(d.date))
        return parts.joined(separator: "\n")
    }

    @objc private func hintClicked() {
        guard hintToggles, let model else { return }
        model.shell.dateMode = model.shell.dateMode == .local ? .original : .local
    }

    @objc private func tableClicked() {
        guard let model else { return }
        if model.tables.contains(nodeID) { model.tables.remove(nodeID) } else { model.tables.insert(nodeID) }
    }

    @objc private func urlClicked() {
        if let url { NSWorkspace.shared.open(url) }
    }

    @objc private func copyClicked() { model?.copyValue(nodeID) }
    @objc private func pathClicked() { model?.copyPath(nodeID) }
}
