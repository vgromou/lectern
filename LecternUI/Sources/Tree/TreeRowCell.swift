import AppKit

/// Callbacks of a row's hint and hover buttons.
struct TreeRowActions {
    var toggleDates: () -> Void
    var toggleTable: () -> Void
    var copyValue: () -> Void
    var copyPath: () -> Void
    var tableOn: Bool
}

/// One tree row: label runs, swatch or thumbnail, hint, and hover actions (table, open link, copy value, copy path).
final class TreeRowCell: NSTableCellView {
    static let reuseID = NSUserInterfaceItemIdentifier("TreeRowCell")

    private let label = NSTextField(labelWithString: "")
    private let swatch = NSView()
    private let thumb = NSImageView()
    private let hint = NSButton()
    private let tableButton = HoverIconButton()
    private let urlButton = HoverIconButton()
    private let copyButton = HoverIconButton()
    private let pathButton = HoverIconButton()
    private let actions = NSStackView()
    private var content = RowContent()
    private var hits: [TreeHit] = []
    private var current: TreeHit?
    private var fontSize: CGFloat = 13
    private var callbacks: TreeRowActions?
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

        func iconButton(_ b: HoverIconButton, _ symbol: String?, _ title: String?, _ tip: String, _ sel: Selector) {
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
        iconButton(tableButton, "tablecells", String(localized: "Table"), String(localized: "Show repeated records as a table"), #selector(tableClicked))
        tableButton.font = .systemFont(ofSize: 11, weight: .semibold)
        tableButton.isAccent = true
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
        didSet { render() }
    }

    func setHover(_ on: Bool) {
        hovering = on
        updateActions()
    }

    /// Row actions show on hover; a shown table keeps its (filled) Table button so it can be turned off.
    private func updateActions() {
        let tableOn = callbacks?.tableOn ?? false
        tableButton.isHidden = !content.canTable || !(hovering || tableOn)
        urlButton.isHidden = content.url == nil || !hovering
        copyButton.isHidden = !hovering
        pathButton.isHidden = !hovering
        actions.isHidden = !(hovering || (tableOn && content.canTable))
    }

    func configure(content: RowContent, hits: [TreeHit], current: TreeHit?, fontSize: CGFloat, thumbnail: NSImage?, actions: TreeRowActions) {
        self.content = content
        self.hits = hits
        self.current = current
        self.fontSize = fontSize
        self.callbacks = actions
        thumb.image = thumbnail
        render()
    }

    private func render() {
        let emphasized = backgroundStyle == .emphasized
        func color(_ c: NSColor) -> NSColor { emphasized ? .alternateSelectedControlTextColor : c }
        let s = NSMutableAttributedString()
        // Offsets of each searchable field inside the label.
        var fieldStart: [SearchField: Int] = [:]
        for run in content.runs {
            var font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: run.bold ? .medium : .regular)
            if run.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            if let f = run.field, fieldStart[f] == nil { fieldStart[f] = s.length }
            s.append(NSAttributedString(string: run.text, attributes: [.font: font, .foregroundColor: color(run.role.nsColor)]))
        }
        for h in hits {
            guard let start = fieldStart[h.field] else { continue }
            let r = NSRange(location: start + h.range.location, length: h.range.length)
            guard NSMaxRange(r) <= s.length else { continue }
            let isCurrent = current?.field == h.field && current?.range == h.range
            s.addAttribute(.backgroundColor, value: isCurrent ? Palette.current : Palette.match, range: r)
            if !emphasized { s.addAttribute(.foregroundColor, value: NSColor.black, range: r) }
        }
        label.attributedStringValue = s
        label.toolTip = content.typeName.isEmpty ? nil : content.typeName

        swatch.isHidden = content.swatch == nil
        swatch.layer?.backgroundColor = content.swatch?.cgColor
        thumb.isHidden = thumb.image == nil || content.thumbnail == nil

        hint.isHidden = content.hint.isEmpty
        var attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: max(10, fontSize - 1.5)),
            .foregroundColor: color(content.hintAccent ? .controlAccentColor : .secondaryLabelColor),
        ]
        if content.hintIsDate { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue }
        hint.attributedTitle = NSAttributedString(string: content.hint, attributes: attrs)
        hint.toolTip = content.hintTip.isEmpty ? nil : content.hintTip
        hint.isEnabled = content.hintIsDate

        let tableOn = callbacks?.tableOn ?? false
        tableButton.isOn = tableOn
        tableButton.isEmphasized = emphasized
        copyButton.toolTip = content.copyTitle
        copyButton.setAccessibilityLabel(content.copyTitle)
        pathButton.title = content.pathGlyph
        pathButton.toolTip = String(localized: "Copy Path") + " " + content.pathText
        for b in [urlButton, copyButton, pathButton] {
            b.isEmphasized = emphasized
            b.contentTintColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        }
        updateActions()
        setAccessibilityLabel(s.string + (content.hint.isEmpty ? "" : ", " + content.hint))
    }

    @objc private func hintClicked() {
        if content.hintIsDate { callbacks?.toggleDates() }
    }

    @objc private func tableClicked() { callbacks?.toggleTable() }

    @objc private func urlClicked() {
        if let url = content.url { NSWorkspace.shared.open(url) }
    }

    @objc private func copyClicked() { callbacks?.copyValue() }
    @objc private func pathClicked() { callbacks?.copyPath() }
}

/// Small borderless button of a tree row: a capsule background on hover and while pressed, like the
/// accessory buttons of the system. An accent button (Table) has a blue label, and a blue fill with a white
/// label while it is on.
final class HoverIconButton: NSButton {
    private var area: NSTrackingArea?
    private var hovering = false { didSet { if hovering != oldValue { updateLook() } } }
    var isAccent = false { didSet { updateLook() } }
    var isOn = false { didSet { if isOn != oldValue { updateLook() } } }
    /// The row is selected in the key window (white content on the accent row).
    var isEmphasized = false { didSet { if isEmphasized != oldValue { updateLook() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override class var cellClass: AnyClass? {
        get { WholeButtonCell.self }
        set {}
    }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.height = max(size.height + 4, 20)
        // Round buttons for icons, capsules with even side room for titles.
        size.width = title.isEmpty ? max(size.width + 6, size.height) : size.width + 12
        return size
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override var isHighlighted: Bool {
        didSet { updateLook() }
    }

    override var isHidden: Bool {
        didSet { if isHidden { hovering = false } }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLook()
    }

    private func updateLook() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill: NSColor
            if isAccent && isOn {
                fill = isEmphasized ? NSColor.white.withAlphaComponent(isHighlighted ? 0.45 : 0.3)
                    : NSColor.controlAccentColor.blended(withFraction: isHighlighted ? 0.2 : hovering ? 0.1 : 0, of: .black) ?? .controlAccentColor
                contentTintColor = .white
            } else if isAccent {
                let base: NSColor = isEmphasized ? .white : .controlAccentColor
                fill = base.withAlphaComponent(isHighlighted ? 0.25 : hovering ? 0.14 : 0)
                contentTintColor = isEmphasized ? .alternateSelectedControlTextColor : .controlAccentColor
            } else {
                let base: NSColor = isEmphasized ? .white : .labelColor
                fill = base.withAlphaComponent(isHighlighted ? 0.16 : hovering ? 0.08 : 0)
            }
            layer?.backgroundColor = fill.cgColor
        }
    }
}

/// A borderless button cell takes clicks only on its icon or title: the copy button answered in the middle 9 of its
/// 20 points. This one takes them anywhere in the button.
final class WholeButtonCell: NSButtonCell {
    override func hitTest(for event: NSEvent, in cellFrame: NSRect, of controlView: NSView) -> NSCell.HitResult {
        let point = controlView.convert(event.locationInWindow, from: nil)
        return cellFrame.contains(point) ? .contentArea : []
    }
}
