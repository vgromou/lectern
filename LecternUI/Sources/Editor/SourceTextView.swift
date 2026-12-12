import SwiftUI
import AppKit

/// Text view used for the read-only text view, the Markdown source and the editor.
/// TextKit 2 `NSTextView` in an overlay-scroller `NSScrollView`, with a line-number ruler,
/// syntax colours as rendering attributes (applied lazily around the viewport),
/// wavy error underlines, error line highlight and Xcode-like message pills.
public struct SourceTextView: NSViewRepresentable {
    public var text: String
    public var isEditable: Bool
    public var wraps: Bool
    public var fontSize: CGFloat
    public var syntax: SyntaxDecorations
    public var search: SearchDecorations
    public var reveal: RevealRequest?
    /// Display line → line number shown in the gutter (folded text keeps the file's numbers).
    public var lineNumbers: [Int]?
    /// Display lines with a fold triangle, and whether each is collapsed. The toggle callback gets the line and whether ⌥ was held (recursive).
    public var folds: [Int: Bool]
    /// Display lines drawn as selected.
    public var selectedLines: IndexSet
    public var onTextChange: ((String) -> Void)?
    public var onEscape: (() -> Void)?
    public var onToggleFold: ((Int, Bool) -> Void)?
    public var onClickLine: ((Int, NSEvent.ModifierFlags) -> Void)?
    /// 0-based line at the top of the viewport, reported as the reader scrolls.
    public var onTopLine: ((Int) -> Void)?

    public init(text: String, isEditable: Bool = false, wraps: Bool = false, fontSize: CGFloat = 13,
                syntax: SyntaxDecorations = .init(), search: SearchDecorations = .init(), reveal: RevealRequest? = nil,
                lineNumbers: [Int]? = nil, folds: [Int: Bool] = [:], selectedLines: IndexSet = [],
                onTextChange: ((String) -> Void)? = nil, onEscape: (() -> Void)? = nil,
                onToggleFold: ((Int, Bool) -> Void)? = nil, onClickLine: ((Int, NSEvent.ModifierFlags) -> Void)? = nil,
                onTopLine: ((Int) -> Void)? = nil) {
        self.text = text
        self.isEditable = isEditable
        self.wraps = wraps
        self.fontSize = fontSize
        self.syntax = syntax
        self.search = search
        self.reveal = reveal
        self.lineNumbers = lineNumbers
        self.folds = folds
        self.selectedLines = selectedLines
        self.onTextChange = onTextChange
        self.onEscape = onEscape
        self.onToggleFold = onToggleFold
        self.onClickLine = onClickLine
        self.onTopLine = onTopLine
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> NSScrollView {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layoutManager.textContainer = container

        let tv = LecternTextView(frame: .zero, textContainer: container)
        tv.coordinator = context.coordinator
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.textColor = .labelColor
        tv.textContainerInset = NSSize(width: 6, height: 10)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.delegate = context.coordinator
        tv.setAccessibilityIdentifier("source-text")

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = tv
        scroll.automaticallyAdjustsContentInsets = true

        let ruler = LineNumberRuler(textView: tv)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true

        let c = context.coordinator
        c.textView = tv
        c.ruler = ruler
        scroll.contentView.postsBoundsChangedNotifications = true
        c.observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak c] _ in
            MainActor.assumeIsolated { c?.viewportChanged() }
        }
        scroll.applyOverlayInsets(context.environment.overlayInsets)
        update(c, force: true)
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        scroll.applyOverlayInsets(context.environment.overlayInsets)
        update(context.coordinator, force: false)
    }

    public static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        if let o = coordinator.observer { NotificationCenter.default.removeObserver(o) }
    }

    @MainActor private func update(_ c: Coordinator, force: Bool) {
        guard let tv = c.textView else { return }
        c.parent = self
        var textChanged = false
        // Compared with the text last set or typed: comparing with tv.string went character by character through the
        // text view's storage at every update (over a second for a few megabytes).
        if force || (text != c.lastText && !c.isEditingFromView) {
            let selection = tv.selectedRanges
            tv.string = text
            c.lastText = text
            if !force, tv.isEditable { tv.selectedRanges = clamp(selection, to: (text as NSString).length) }
            textChanged = true
        }
        if force || c.lines == nil || textChanged {
            c.lines = UTF16Lines(c.lastText)
        }
        if force, isEditable {
            // The editor takes the keyboard as soon as it opens.
            DispatchQueue.main.async { [weak tv] in tv?.window?.makeFirstResponder(tv) }
        }
        tv.isEditable = isEditable
        tv.isSelectable = true
        if force || c.fontSize != fontSize {
            c.fontSize = fontSize
            let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            tv.font = font
            tv.typingAttributes = [.font: font, .foregroundColor: NSColor.labelColor]
            textChanged = true
        }
        if force || c.wraps != wraps {
            c.wraps = wraps
            if let container = tv.textContainer {
                // The container always takes the view's width. A container wider than the view (the usual way to keep
                // long lines unwrapped) made the system lay out the whole text to find the widest line: seconds for
                // a file of a few megabytes, each time the view appeared. Unwrapped text gets a view as wide as its
                // longest line instead (see updateWidth).
                container.widthTracksTextView = true
                tv.isHorizontallyResizable = false
                if wraps {
                    tv.autoresizingMask = [.width]
                    tv.enclosingScrollView?.hasHorizontalScroller = false
                    if let clip = tv.enclosingScrollView?.contentView { tv.setFrameSize(NSSize(width: clip.bounds.width, height: tv.frame.height)) }
                } else {
                    tv.autoresizingMask = []
                    tv.enclosingScrollView?.hasHorizontalScroller = true
                }
            }
        }
        if !wraps { c.updateWidth(measure: textChanged || force, newText: textChanged || force) }
        if textChanged || c.syntaxVersion != syntax.version || c.lastSearch != search {
            c.syntaxVersion = syntax.version
            c.lastSearch = search
            c.resetAttributes()
        }
        c.ruler?.lineNumbers = lineNumbers
        c.ruler?.folds = folds
        // Sized before the text is laid out: widening it later moved the clip view, and AppKit scrolled wide text
        // sideways by as much to keep it in place.
        if let ruler = c.ruler, let needed = ruler.neededThickness(), abs(ruler.ruleThickness - needed) > 1 {
            ruler.ruleThickness = needed
            tv.enclosingScrollView?.tile()
        }
        tv.selectedLineSet = selectedLines
        tv.needsDisplay = true
        c.ruler?.needsDisplay = true
        if let reveal, reveal != c.lastReveal {
            c.lastReveal = reveal
            DispatchQueue.main.async { c.performReveal(reveal) }
        }
    }

    private func clamp(_ ranges: [NSValue], to length: Int) -> [NSValue] {
        ranges.map {
            let r = $0.rangeValue
            let loc = min(r.location, length)
            return NSValue(range: NSRange(location: loc, length: min(r.length, length - loc)))
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SourceTextView?
        weak var textView: LecternTextView?
        /// The text last put in the view or typed in it.
        var lastText = ""
        /// Width the unwrapped text needs: its longest line, widened when a line turns out wider on screen.
        private var contentWidth: CGFloat = 0

        private var lastLeftInset: CGFloat = 0

        /// Unwrapped text: makes the view as wide as the longest line (at least as wide as the scroll view).
        func updateWidth(measure: Bool, newText: Bool = false) {
            guard let tv = textView, let clip = tv.enclosingScrollView?.contentView else { return }
            if measure {
                let font = tv.font ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
                let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
                let padding = 2 * (tv.textContainerInset.width + (tv.textContainer?.lineFragmentPadding ?? 5))
                contentWidth = CGFloat(lines?.longest ?? 0) * advance + padding + 20
            }
            // The visible width: the floating outline's room at the trailing edge is a content inset.
            let visible = clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right
            let width = max(visible, contentWidth).rounded(.down)
            if abs(tv.frame.width - width) > 0.5 { tv.setFrameSize(NSSize(width: width, height: tv.frame.height)) }
            // Text wider than the view was left at x = 0 when the line number ruler came in as a left inset, so its
            // first characters sat under the ruler. New text, or a new inset, starts at the inset unless the text was
            // scrolled further.
            let left = clip.contentInsets.left
            if newText || left != lastLeftInset, clip.bounds.minX > -left, clip.bounds.minX <= 0 {
                clip.scroll(to: NSPoint(x: -left, y: clip.bounds.minY))
                tv.enclosingScrollView?.reflectScrolledClipView(clip)
            }
            lastLeftInset = left
        }

        /// A line on screen wrapped (wide characters take more room than the estimate): widen the view to fit it.
        private func widenForWrappedLines() {
            guard wraps == false, let tv = textView, let tlm = tv.textLayoutManager,
                  let viewport = tlm.textViewportLayoutController.viewportRange else { return }
            var needed: CGFloat = 0
            tlm.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
                if fragment.rangeInElement.location.compare(viewport.endLocation) != .orderedAscending { return false }
                let lines = fragment.textLineFragments
                if lines.count > 1 { needed = max(needed, lines.reduce(0) { $0 + $1.typographicBounds.width }) }
                return true
            }
            guard needed > 0 else { return }
            let padding = 2 * (tv.textContainerInset.width + (tv.textContainer?.lineFragmentPadding ?? 5))
            contentWidth = max(contentWidth, needed + padding + 20)
            updateWidth(measure: false)
        }

        weak var ruler: LineNumberRuler?
        var observer: (any NSObjectProtocol)?
        var lines: UTF16Lines?
        var fontSize: CGFloat = 0
        var wraps: Bool?
        var syntaxVersion = -1
        var lastSearch: SearchDecorations?
        var lastReveal: RevealRequest?
        var lastTopLine = -1
        var isEditingFromView = false
        /// Chunks of the text (by UTF-16 offset / chunkSize) that already have colours.
        private var appliedChunks = Set<Int>()
        private let chunkSize = 32_768

        var issues: [TextIssue] { parent?.syntax.issues ?? [] }

        public func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            isEditingFromView = true
            // A native copy: the bridged string of the text view is slow to compare and to read.
            var text = tv.string
            text.makeContiguousUTF8()
            lastText = text
            lines = UTF16Lines(text)
            if wraps == false { updateWidth(measure: true) }
            parent?.onTextChange?(text)
            isEditingFromView = false
            ruler?.needsDisplay = true
        }

        func resetAttributes() {
            guard let tv = textView, let tlm = tv.textLayoutManager else { return }
            let whole = tlm.documentRange
            tlm.removeRenderingAttribute(.foregroundColor, for: whole)
            tlm.removeRenderingAttribute(.backgroundColor, for: whole)
            tlm.removeRenderingAttribute(.underlineStyle, for: whole)
            appliedChunks.removeAll()
            applySearch()
            viewportChanged()
        }

        func viewportChanged() {
            // Only what is laid out on screen. Before the view is in a window its visible rect is the whole
            // document, and asking for the fragment at its bottom laid out the whole file: a 300 MB file hung.
            guard let tv = textView, tv.window != nil, let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager,
                  let viewport = tlm.textViewportLayoutController.viewportRange else { return }
            let startOffset = tcm.offset(from: tlm.documentRange.location, to: viewport.location)
            if let report = parent?.onTopLine, let lines {
                let line = lines.line(at: startOffset)
                if line != lastTopLine {
                    lastTopLine = line
                    DispatchQueue.main.async { report(line) }
                }
            }
            let endOffset = tcm.offset(from: tlm.documentRange.location, to: viewport.endLocation)
            let first = max(0, startOffset / chunkSize - 1)
            let last = endOffset / chunkSize + 1
            for chunk in first...last where !appliedChunks.contains(chunk) {
                appliedChunks.insert(chunk)
                applyTokens(in: NSRange(location: chunk * chunkSize, length: chunkSize))
            }
            ruler?.needsDisplay = true
        }

        private var viewportPending = false

        /// The viewport was laid out (on scrolling, resizing or a new text): colour it on the next turn, outside layout.
        func viewportLaidOut() {
            guard !viewportPending else { return }
            viewportPending = true
            DispatchQueue.main.async { [weak self] in
                self?.viewportPending = false
                self?.widenForWrappedLines()
                self?.viewportChanged()
            }
        }

        private func textRange(_ r: NSRange) -> NSTextRange? {
            guard let tlm = textView?.textLayoutManager, let tcm = tlm.textContentManager else { return nil }
            let doc = tlm.documentRange
            guard let start = tcm.location(doc.location, offsetBy: r.location),
                  let end = tcm.location(start, offsetBy: r.length) else { return nil }
            return NSTextRange(location: start, end: end)
        }

        private func applyTokens(in window: NSRange) {
            guard let tv = textView, let tlm = tv.textLayoutManager, let tokens = parent?.syntax.tokens, !tokens.isEmpty else { return }
            let length = lines?.length ?? 0
            guard window.location < length else { return }
            // First token that ends after the window start.
            var lo = 0, hi = tokens.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if NSMaxRange(tokens[mid].range) <= window.location { lo = mid + 1 } else { hi = mid }
            }
            var i = lo
            let end = NSMaxRange(window)
            while i < tokens.count, tokens[i].range.location < end {
                let t = tokens[i]
                i += 1
                guard let color = Palette.foreground(t.kind) else { continue }
                let r = NSIntersectionRange(t.range, NSRange(location: 0, length: length))
                guard r.length > 0, let tr = textRange(r) else { continue }
                tlm.addRenderingAttribute(.foregroundColor, value: color, for: tr)
            }
        }

        private func applySearch() {
            guard let tv = textView, let tlm = tv.textLayoutManager, let s = parent?.search else { return }
            let length = lines?.length ?? 0
            for (i, m) in s.matches.enumerated() where NSMaxRange(m) <= length {
                guard let tr = textRange(m) else { continue }
                let color = i == s.current ? Palette.current : Palette.match
                tlm.addRenderingAttribute(.backgroundColor, value: color, for: tr)
            }
        }

        func performReveal(_ r: RevealRequest) {
            guard let tv = textView else { return }
            let length = (tv.string as NSString).length
            let loc = min(r.location, length)
            let range = NSRange(location: loc, length: min(r.length, length - loc))
            if let tr = textRange(range) {
                tv.textLayoutManager?.ensureLayout(for: tr)
            }
            if let rect = rects(for: NSRange(location: range.location, length: 0)).first ?? rects(for: range).first,
               let scroll = tv.enclosingScrollView {
                let clip = scroll.contentView
                let insets = clip.contentInsets
                let top = scroll.coveredTop
                let shown = NSRect(x: 0, y: clip.bounds.minY + top, width: 1, height: clip.bounds.height - top - insets.bottom)
                let y: CGFloat? = {
                    if r.atTop { return rect.minY - tv.textContainerInset.height - top }
                    // Already in view: stay. Otherwise bring it to the middle.
                    if rect.minY >= shown.minY && rect.maxY <= shown.maxY { return nil }
                    return rect.midY - top - shown.height / 2
                }()
                if let y {
                    let maxY = max(-insets.top, tv.frame.height - clip.bounds.height + insets.bottom)
                    glide(scroll, to: NSPoint(x: clip.bounds.minX, y: min(max(y, -insets.top), maxY)))
                }
            } else {
                tv.scrollRangeToVisible(range)
            }
            if r.select {
                tv.setSelectedRange(range)
                tv.window?.makeFirstResponder(tv)
            }
            if range.length > 0 { tv.showFindIndicator(for: range) }
            viewportChanged()
        }

        /// Scrolls smoothly to a point, or at once with Reduce Motion or when the distance is tiny.
        private func glide(_ scroll: NSScrollView, to target: NSPoint) {
            let clip = scroll.contentView
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || abs(clip.bounds.minY - target.y) < 2 {
                clip.scroll(to: target)
                scroll.reflectScrolledClipView(clip)
                return
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                clip.animator().setBoundsOrigin(target)
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    scroll.reflectScrolledClipView(clip)
                    self?.viewportChanged()
                }
            }
        }

        /// Rectangles (view coordinates) of a UTF-16 range.
        func rects(for r: NSRange) -> [NSRect] {
            guard let tv = textView, let tlm = tv.textLayoutManager, let tr = textRange(r) else { return [] }
            var out: [NSRect] = []
            let origin = tv.textContainerOrigin
            tlm.enumerateTextSegments(in: tr, type: .standard, options: []) { _, rect, _, _ in
                out.append(rect.offsetBy(dx: origin.x, dy: origin.y))
                return true
            }
            return out
        }

        /// Frame (view coordinates) of a whole display line.
        func lineFrame(_ line: Int) -> NSRect? {
            guard let tv = textView, let lines, line < lines.count else { return nil }
            let r = lines.range(ofLine: line, in: tv.string as NSString)
            let rs = rects(for: NSRange(location: r.location, length: max(r.length, 0)))
            guard var u = rs.first else { return nil }
            for x in rs.dropFirst() { u = u.union(x) }
            return u
        }
    }
}

/// NSTextView that draws error marks and forwards Esc.
final class LecternTextView: NSTextView {
    weak var coordinator: SourceTextView.Coordinator?
    var selectedLineSet = IndexSet()

    // Read-only text (reading mode, Quick Look) keeps the arrow pointer: the I-beam suggests typing. Text can still
    // be selected and copied.
    override var isEditable: Bool {
        didSet { if oldValue != isEditable { window?.invalidateCursorRects(for: self) } }
    }

    /// The scroll view changed size (window resize, the line number ruler appearing): unwrapped text keeps a view at
    /// least as wide as the scroll view.
    override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        if coordinator?.wraps == false { coordinator?.updateWidth(measure: false) }
    }

    /// Colours what was just laid out on screen.
    override func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        super.textViewportLayoutControllerDidLayout(controller)
        coordinator?.viewportLaidOut()
    }

    override func resetCursorRects() {
        if isEditable { super.resetCursorRects() } else { addCursorRect(visibleRect, cursor: .arrow) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isEditable { super.cursorUpdate(with: event) } else { NSCursor.arrow.set() }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if !isEditable { NSCursor.arrow.set() }
    }

    override func cancelOperation(_ sender: Any?) {
        if let esc = coordinator?.parent?.onEscape { esc() } else { super.cancelOperation(sender) }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard !isEditable, let c = coordinator, let click = c.parent?.onClickLine, let lines = c.lines else { return }
        let r = selectedRange()
        guard r.length == 0 else { return }
        click(lines.line(at: r.location), event.modifierFlags)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let c = coordinator else { return }
        let width = max(bounds.width, rect.maxX)
        if !selectedLineSet.isEmpty {
            NSColor.unemphasizedSelectedContentBackgroundColor.withAlphaComponent(0.6).setFill()
            for line in selectedLineSet {
                guard let f = c.lineFrame(line), f.intersects(rect.insetBy(dx: -1, dy: -40)) else { continue }
                NSRect(x: 0, y: f.minY, width: width, height: f.height).fill()
            }
        }
        let errorLines = Set(c.issues.map(\.line))
        guard !errorLines.isEmpty else { return }
        Palette.errorLine.setFill()
        for line in errorLines {
            guard let f = c.lineFrame(line), f.maxY >= rect.minY - 40, f.minY <= rect.maxY + 40 else { continue }
            NSRect(x: 0, y: f.minY, width: width, height: f.height).fill(using: .sourceOver)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let c = coordinator, !c.issues.isEmpty else { return }
        let text = string as NSString
        var pillDone = Set<Int>()
        for issue in c.issues {
            let len = text.length
            var r = issue.range
            if r.location >= len { r = NSRange(location: max(0, len - 1), length: len > 0 ? 1 : 0) }
            if r.length == 0, r.location < len { r.length = 1 }
            r.length = min(r.length, len - r.location)
            for rect in c.rects(for: r) where rect.intersects(dirtyRect.insetBy(dx: -4, dy: -8)) {
                drawWave(under: rect)
            }
            if !pillDone.contains(issue.line), let f = c.lineFrame(issue.line), f.maxY >= dirtyRect.minY - 30, f.minY <= dirtyRect.maxY + 30 {
                pillDone.insert(issue.line)
                drawPill(issue.message, after: f)
            }
        }
    }

    private func drawWave(under rect: NSRect) {
        let path = NSBezierPath()
        let y = rect.maxY - 1.5
        let step: CGFloat = 2.5
        var x = rect.minX
        path.move(to: NSPoint(x: x, y: y))
        var up = true
        let end = max(rect.maxX, rect.minX + step * 2)
        while x < end {
            x += step
            path.line(to: NSPoint(x: x, y: up ? y - 2 : y))
            up.toggle()
        }
        path.lineWidth = 1.2
        Palette.errorText.setStroke()
        path.stroke()
    }

    private func drawPill(_ message: String, after frame: NSRect) {
        let size = max(10, (font?.pointSize ?? 13) - 2)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: Palette.errorText,
        ]
        let s = NSAttributedString(string: message, attributes: attrs)
        let textSize = s.size()
        let x = max(frame.maxX + 24, textContainerOrigin.x + 24)
        let h = min(frame.height - 2, textSize.height + 2)
        let pill = NSRect(x: x, y: frame.minY + (frame.height - h) / 2, width: textSize.width + 14, height: h)
        Palette.nsColor("ErrorBackground").setFill()
        NSBezierPath(roundedRect: pill, xRadius: h / 2, yRadius: h / 2).fill()
        s.draw(at: NSPoint(x: pill.minX + 7, y: pill.minY + (h - textSize.height) / 2))
    }
}

/// Gutter with line numbers (red on error lines) and fold triangles.
final class LineNumberRuler: NSRulerView {
    weak var textView: LecternTextView?
    var lineNumbers: [Int]?
    var folds: [Int: Bool] = [:]

    init(textView: LecternTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 44
    }

    required init(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Room for the largest line number and the fold arrows.
    func neededThickness() -> CGFloat? {
        guard let tv = textView, let lines = tv.coordinator?.lines else { return nil }
        let fontSize = max(9, (tv.font?.pointSize ?? 13) - 2)
        let maxNumber = lineNumbers?.last ?? lines.count
        let digits = max(3, String(maxNumber).count)
        return CGFloat(digits) * fontSize * 0.62 + (folds.isEmpty ? 16 : 26)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView, let c = tv.coordinator, let lines = c.lines,
              let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return }
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let fontSize = max(9, (tv.font?.pointSize ?? 13) - 2)
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
        let errorLines = Set(c.issues.map(\.line))
        if let needed = neededThickness(), abs(ruleThickness - needed) > 1 {
            DispatchQueue.main.async { self.ruleThickness = needed }
        }
        let visible = tv.visibleRect
        let origin = tv.textContainerOrigin
        var location = tlm.textLayoutFragment(for: CGPoint(x: 0, y: visible.minY))?.rangeInElement.location ?? tlm.documentRange.location
        let foldWidth: CGFloat = folds.isEmpty ? 0 : 12
        tlm.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
            if frame.minY > visible.maxY { return false }
            location = fragment.rangeInElement.location
            let offset = tcm.offset(from: tlm.documentRange.location, to: location)
            let line = lines.line(at: offset)
            let firstLine = fragment.textLineFragments.first
            let lineHeight = firstLine?.typographicBounds.height ?? frame.height
            let y = self.convert(NSPoint(x: 0, y: frame.minY + (firstLine?.typographicBounds.minY ?? 0)), from: tv).y
            let number = self.lineNumbers.flatMap { line < $0.count ? $0[line] : nil } ?? line + 1
            let isError = errorLines.contains(line)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: isError ? NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold) : font,
                .foregroundColor: isError ? Palette.errorText : Palette.lineNumber,
            ]
            let s = NSAttributedString(string: "\(number)", attributes: attrs)
            let size = s.size()
            s.draw(at: NSPoint(x: self.ruleThickness - foldWidth - 8 - size.width, y: y + (lineHeight - size.height) / 2))
            if let collapsed = self.folds[line] {
                let cx = self.ruleThickness - foldWidth / 2 - 5
                let cy = y + lineHeight / 2
                let p = NSBezierPath()
                if collapsed {
                    p.move(to: NSPoint(x: cx - 2, y: cy - 3.5)); p.line(to: NSPoint(x: cx + 2, y: cy)); p.line(to: NSPoint(x: cx - 2, y: cy + 3.5))
                } else {
                    p.move(to: NSPoint(x: cx - 3.5, y: cy - 2)); p.line(to: NSPoint(x: cx, y: cy + 2)); p.line(to: NSPoint(x: cx + 3.5, y: cy - 2))
                }
                p.lineWidth = 1.5
                p.lineCapStyle = .round
                p.lineJoinStyle = .round
                NSColor.secondaryLabelColor.setStroke()
                p.stroke()
            }
            return true
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let tv = textView, let c = tv.coordinator, let lines = c.lines, let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return }
        let p = tv.convert(event.locationInWindow, from: nil)
        let origin = tv.textContainerOrigin
        guard let fragment = tlm.textLayoutFragment(for: CGPoint(x: 0, y: p.y - origin.y)) else { return }
        let line = lines.line(at: tcm.offset(from: tlm.documentRange.location, to: fragment.rangeInElement.location))
        if folds[line] != nil {
            c.parent?.onToggleFold?(line, event.modifierFlags.contains(.option))
        } else if let click = c.parent?.onClickLine {
            click(line, event.modifierFlags)
        }
    }
}

