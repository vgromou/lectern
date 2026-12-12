import SwiftUI
import AppKit

/// A heading in the table of contents, with the number of search matches in its section.
public struct TOCEntry: Identifiable, Hashable, Sendable {
    public var id: String { slug }
    public var slug: String
    public var title: String
    public var level: Int
    public var line: Int
    public var hits: Int
}

/// One search hit for the Search Results sidebar (rendered text or source lines).
public struct MarkdownHit: Identifiable, Hashable, Sendable {
    public var id: Int
    public var sectionTitle: String
    public var before: String
    public var hit: String
    public var after: String
}

/// Lectern Markdown: rendered view (markdown-it in a `WebPage`), highlighted source, a table of contents
/// (sidebar and floating rail), search across rendered text and code, dialects and copy formats.
@Observable @MainActor
public final class MarkdownFormat: ReaderFormat {
    public let shell: ShellState
    public let renderer = MarkdownRenderer()

    public private(set) var text = ""
    public private(set) var analysis = MarkdownAnalysis.analyze("")
    public private(set) var dialect: MarkdownDialect
    /// Languages picked by hand for code blocks, by block key (remembered per file).
    public private(set) var languages: [String: String]
    public private(set) var wide: Bool
    public private(set) var floatingTOC: Bool
    private(set) var sourceSyntax = SyntaxDecorations()
    private(set) var sourceMatches: [NSRange] = []
    public private(set) var hits: [MarkdownHit] = []
    /// Search matches per heading slug (TOC entries only).
    public private(set) var sectionHits: [String: Int] = [:]
    /// Heading at the top of the source view.
    private(set) var sourceActive: String?
    private var version = 0
    private var searchSerial = 0

    public init(shell: ShellState) {
        self.shell = shell
        dialect = FileMemory.value(shell.fileURL, "dialect", default: MarkdownDialect.auto)
        languages = FileMemory.dictionary(shell.fileURL, "langs")
        wide = UserDefaults.standard.bool(forKey: Self.wideKey)
        floatingTOC = UserDefaults.standard.object(forKey: Self.floatingKey) as? Bool ?? true
        renderer.onCopy = { [weak self] in self?.shell.copy($0, toast: String(localized: "Code copied")) }
        renderer.onLanguage = { [weak self] key, lang in self?.setLanguage(lang, for: key) }
        renderer.onOpen = { [weak self] in self?.open($0) }
        renderer.onPlantUML = { [weak self] i, src, explicit in self?.renderPlantUML(i, src, explicit: explicit) }
        renderer.onImage = { [weak self] id, url in self?.loadImage(id, url) }
    }

    static let wideKey = "markdownWideColumn"
    static let floatingKey = "markdownFloatingTOC"

    // MARK: Loading

    public func reload(_ text: String) async {
        let start = Date()
        let result = await Task.detached(priority: .userInitiated) { MarkdownAnalysis.analyze(text) }.value
        shell.parseSeconds = Date().timeIntervalSince(start)
        self.text = text
        analysis = result
        version += 1
        sourceSyntax = SyntaxDecorations(version: version, tokens: CodeHighlighter.shared.decorate(markdown: text, overrides: languages), issues: [])
        render(keepPosition: true)
    }

    var enabledFeatures: Set<MarkdownFeature> {
        dialect == .auto ? Set(MarkdownFeature.allCases) : dialect.supported
    }

    /// Text size in the rendered view: 16 px at the default editor size, scaled with zoom.
    var renderedFontSize: Int { Int((16 * shell.fontSize / Preferences.defaultFontSize).rounded()) }

    func render(keepPosition: Bool) {
        let headings: [[String: Any]] = analysis.headings.map { ["slug": $0.slug, "title": $0.title, "level": $0.level] }
        renderer.render(text, RenderOptions(
            features: enabledFeatures.map(\.rawValue).sorted(),
            dialect: dialect.rawValue,
            fontSize: renderedFontSize,
            wide: wide,
            baseURL: MarkdownRenderer.baseURL(for: shell.fileURL),
            remoteImages: UserDefaults.standard.bool(forKey: Preferences.showRemoteImagesKey),
            languages: languages,
            headings: headings,
            topInset: renderer.insets.top,
            bottomInset: renderer.insets.bottom,
            scrollTo: keepPosition ? renderer.activeHeading : nil))
        if shell.hasQuery { runSearch() }
    }

    // MARK: Table of contents

    /// H1–H3, without a single title H1 at the top (as in the mockup's outline).
    public var tocEntries: [TOCEntry] {
        var toc = analysis.tableOfContents
        if toc.filter({ $0.level == 1 }).count == 1, toc.first?.level == 1, toc.count > 1 { toc.removeFirst() }
        return toc.map { TOCEntry(slug: $0.slug, title: $0.title, level: $0.level, line: $0.line, hits: sectionHits[$0.slug] ?? 0) }
    }

    /// The heading the reader is in, for both views.
    public var activeHeading: String? {
        let raw = isRendered ? renderer.activeHeading : sourceActive
        return tocSlug(for: raw)
    }

    var isRendered: Bool { shell.contentMode == .structured && !shell.isEditing }

    /// Maps any heading slug to the nearest table-of-contents entry at or before it.
    func tocSlug(for slug: String?) -> String? {
        guard let slug else { return nil }
        let toc = Set(tocEntries.map(\.slug))
        if toc.contains(slug) { return slug }
        guard let i = analysis.headings.firstIndex(where: { $0.slug == slug }) else { return nil }
        for j in stride(from: i, through: 0, by: -1) where toc.contains(analysis.headings[j].slug) {
            return analysis.headings[j].slug
        }
        return nil
    }

    /// Heading slug for a 1-based source line.
    func headingSlug(atLine line: Int) -> String? {
        analysis.headings.last(where: { $0.line <= line })?.slug
    }

    public func go(to slug: String) {
        if isRendered {
            // Selected at once, before the page has scrolled there.
            renderer.activeHeading = slug
            renderer.scrollTo(slug)
        } else if let h = analysis.headings.first(where: { $0.slug == slug }) {
            revealLine(h.line)
            sourceActive = slug
        }
    }

    func revealLine(_ line: Int) {
        let lines = UTF16Lines(shell.isEditing ? shell.buffer.text : text)
        let loc = lines.starts[min(max(0, line - 1), lines.count - 1)]
        shell.requestReveal(utf16: loc, atTop: true)
    }

    func sourceTopLine(_ line: Int) {
        let slug = headingSlug(atLine: line + 1) ?? analysis.headings.first?.slug
        if slug != sourceActive { sourceActive = slug }
    }

    // MARK: ReaderFormat

    public var issues: [ParseIssue] { [] }
    public var structuredAvailable: Bool { true }
    public var canFix: Bool { false }
    public var fixCount: Int { 0 }
    public var statsText: String {
        String(localized: "\(analysis.wordCount) words") + " · " + String(localized: "\(analysis.readingMinutes) min read")
    }
    public var supportsFolding: Bool { false }
    public var inspectorAvailable: Bool { false }
    public var outlineTitle: String { String(localized: "Contents") }
    public var searchPrompt: String { String(localized: "Search") }
    public var copyPrimaryTitle: String { String(localized: "Copy as Markdown (⇧⌘C)") }

    public func copyPrimary() { copyMarkdown() }

    public func copyMenuItems() -> [CopyMenuItem] {
        [
            CopyMenuItem(String(localized: "Whole Document as Markdown"), shortcut: KeyboardShortcut("c", modifiers: [.command, .shift])) { [weak self] in self?.copyMarkdown() },
            CopyMenuItem(String(localized: "As Plain Text"), shortcut: KeyboardShortcut("c", modifiers: [.command, .option])) { [weak self] in self?.copyPlainText() },
            CopyMenuItem(String(localized: "As Rich Text")) { [weak self] in self?.copyRichText() },
        ]
    }

    public func editorDecorations(for text: String, version: Int) -> SyntaxDecorations {
        SyntaxDecorations(version: version, tokens: CodeHighlighter.shared.decorate(markdown: text, overrides: languages), issues: [])
    }

    // MARK: Copy

    func copyMarkdown() {
        shell.copy(shell.buffer.text, toast: String(localized: "Copied as Markdown"))
    }

    func copyPlainText() {
        Task {
            let plain = await renderer.plainText() ?? text
            shell.copy(plain, toast: String(localized: "Copied as plain text"))
        }
    }

    func copyRichText() {
        Task {
            guard let html = await renderer.html() else { return }
            let styled = "<html><head><meta charset=\"utf-8\"><style>body{font-family:-apple-system,Helvetica;font-size:13px} pre,code{font-family:Menlo,monospace;font-size:12px}</style></head><body>\(html)</body></html>"
            let pb = NSPasteboard.general
            pb.clearContents()
            if let attr = try? NSAttributedString(data: Data(styled.utf8), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil),
               let rtf = try? attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
                pb.setData(rtf, forType: .rtf)
                pb.setString(attr.string, forType: .string)
            }
            pb.setString(html, forType: .html)
            shell.show(String(localized: "Copied as rich text"))
        }
    }

    // MARK: Search

    public func runSearch() {
        searchSerial += 1
        let serial = searchSerial
        guard shell.hasQuery else {
            hits = []
            sectionHits = [:]
            sourceMatches = []
            shell.matchCount = 0
            renderer.clearSearch()
            return
        }
        let query = shell.query.trimmingCharacters(in: .whitespaces)
        if isRendered {
            sourceMatches = []
            Task {
                let r = await renderer.search(query)
                guard serial == self.searchSerial else { return }
                hits = r.hits.enumerated().map { MarkdownHit(id: $0.offset, sectionTitle: $0.element.title, before: $0.element.before, hit: $0.element.hit, after: $0.element.after) }
                var counts: [String: Int] = [:]
                for (slug, n) in r.sections { if let t = tocSlug(for: slug) { counts[t, default: 0] += n } }
                sectionHits = counts
                shell.matchCount = r.count
                shell.matchIndex = min(shell.matchIndex, max(0, r.count - 1))
                if r.count > 0 { renderer.setCurrent(shell.matchIndex) }
            }
        } else {
            renderer.clearSearch()
            let source = shell.isEditing ? shell.buffer.text : text
            sourceMatches = SearchEngine.ranges(of: query, in: source)
            let lines = UTF16Lines(source)
            let ns = source as NSString
            var counts: [String: Int] = [:]
            var out: [MarkdownHit] = []
            for (i, m) in sourceMatches.enumerated() {
                let line = lines.line(at: m.location) + 1
                let slug = headingSlug(atLine: line)
                if let t = tocSlug(for: slug) { counts[t, default: 0] += 1 }
                guard i < 300 else { continue }
                let lineRange = lines.range(ofLine: line - 1, in: ns)
                let beforeStart = max(lineRange.location, m.location - 30)
                let afterEnd = min(NSMaxRange(lineRange), NSMaxRange(m) + 50)
                let title = analysis.headings.first(where: { $0.slug == slug })?.title ?? ""
                out.append(MarkdownHit(id: i, sectionTitle: title,
                                       before: ns.substring(with: NSRange(location: beforeStart, length: m.location - beforeStart)),
                                       hit: ns.substring(with: m),
                                       after: ns.substring(with: NSRange(location: NSMaxRange(m), length: max(0, afterEnd - NSMaxRange(m))))))
            }
            hits = out
            sectionHits = counts
            shell.matchCount = sourceMatches.count
            shell.matchIndex = min(shell.matchIndex, max(0, sourceMatches.count - 1))
            revealSourceMatch()
        }
    }

    public func stepMatch(_ delta: Int) {
        let n = shell.matchCount
        guard n > 0 else { return }
        shell.matchIndex = (shell.matchIndex + delta + n) % n
        showMatch(shell.matchIndex)
    }

    func showMatch(_ i: Int) {
        shell.matchIndex = i
        if isRendered { renderer.setCurrent(i) } else { revealSourceMatch() }
    }

    private func revealSourceMatch() {
        guard shell.matchIndex < sourceMatches.count else { return }
        let m = sourceMatches[shell.matchIndex]
        shell.requestReveal(utf16: m.location, length: m.length)
    }

    public func submitSearch() -> Bool { false }

    // MARK: Commands

    public func perform(_ command: ReaderCommand) -> Bool {
        switch command {
        case .copyMarkdown, .copyWhole: copyMarkdown()
        case .copyPlainText: copyPlainText()
        case .copyRichText: copyRichText()
        case .contentMode(let m): setContentMode(m)
        case .toggleFloatingTOC:
            floatingTOC.toggle()
            UserDefaults.standard.set(floatingTOC, forKey: Self.floatingKey)
        case .columnWidth(let w):
            wide = w
            UserDefaults.standard.set(w, forKey: Self.wideKey)
            renderer.setWide(w)
        case .zoomIn, .zoomOut, .zoomReset:
            switch command {
            case .zoomIn: shell.zoom(1)
            case .zoomOut: shell.zoom(-1)
            default: shell.zoom(nil)
            }
            renderer.setFontSize(renderedFontSize)
        default: return false
        }
        return true
    }

    /// Switches Rendered ⇄ Source, keeping the reader in the same section.
    func setContentMode(_ m: ContentMode) {
        guard m != shell.contentMode else { return }
        let section = activeHeading
        shell.contentMode = m
        if !shell.isPreview { FileMemory.set(m.rawValue, shell.fileURL, "view") }
        if let section {
            if m == .structured { renderer.scrollTo(section) } else if let h = analysis.headings.first(where: { $0.slug == section }) {
                sourceActive = section
                revealLine(h.line)
            }
        }
        if shell.hasQuery { runSearch() }
    }

    /// Short ⇧ tap: toggles Rendered and Source.
    func toggleContentMode() {
        guard !shell.isEditing else { return }
        setContentMode(shell.contentMode == .structured ? .text : .structured)
    }

    public func fill(_ state: inout CommandState) {
        state.rawTextAvailable = false
        state.floatingTOC = floatingTOC
        state.wideColumn = wide
    }

    // MARK: Dialects and languages

    public func setDialect(_ d: MarkdownDialect) {
        dialect = d
        FileMemory.set(d == .auto ? nil : d.rawValue, shell.fileURL, "dialect")
        render(keepPosition: true)
    }

    /// Constructs in the document that the chosen dialect shows as plain text.
    public var unrecognized: [MarkdownFeature] { dialect == .auto ? [] : dialect.unrecognized(in: analysis.features) }

    public var dialectNote: String {
        if dialect == .auto {
            let found = MarkdownDialect.dialectsFound(in: analysis.features).map(\.displayName)
            if found.isEmpty {
                return String(localized: "Auto: only standard Markdown found. Code, Mermaid, PlantUML and formulas are recognized in any dialect.")
            }
            return String(localized: "Auto: found constructs from \(ListFormatter.localizedString(byJoining: found)), all rendered. Code, Mermaid, PlantUML and formulas are recognized in any dialect.")
        }
        let missing = unrecognized
        if missing.isEmpty { return String(localized: "All constructs in the document are recognized.") }
        return String(localized: "In this dialect these aren’t recognized: \(missing.map(Self.featureName).joined(separator: ", ")). Code and diagrams are always recognized.")
    }

    /// The short line under a dialect in the menu: what Auto found, or what the chosen dialect leaves as text.
    /// Menu lines don't wrap, so long lists are cut ("GitHub (GFM), Obsidian +2"); the full text is the tooltip.
    public func dialectSubtitle(_ d: MarkdownDialect) -> String? {
        if d == .auto {
            let found = MarkdownDialect.dialectsFound(in: analysis.features).map(\.displayName)
            return found.isEmpty ? String(localized: "standard Markdown only") : String(localized: "found: \(Self.shortList(found))")
        }
        guard d == dialect else { return nil }
        let missing = unrecognized.map(Self.featureName)
        return missing.isEmpty ? String(localized: "everything recognized") : String(localized: "not recognized: \(Self.shortList(missing))")
    }

    static func shortList(_ items: [String]) -> String {
        guard items.count > 2 else { return ListFormatter.localizedString(byJoining: items) }
        return items.prefix(2).joined(separator: ", ") + " +\(items.count - 2)"
    }

    static func featureName(_ f: MarkdownFeature) -> String {
        switch f {
        case .alerts: String(localized: "[!NOTE] alerts")
        case .issueLinks: String(localized: "issue links MD-142")
        case .wikiLinks: String(localized: "wiki links [[…]]")
        case .highlight: String(localized: "==highlight==")
        case .spoilers: String(localized: "spoilers ||…||")
        case .strikethrough: String(localized: "~~strikethrough~~")
        case .tables: String(localized: "tables")
        case .taskLists: String(localized: "checkboxes")
        case .footnotes: String(localized: "footnotes [^1]")
        case .frontMatter: String(localized: "properties (front matter)")
        }
    }

    func setLanguage(_ lang: String?, for key: String) {
        if let lang { languages[key] = lang } else { languages.removeValue(forKey: key) }
        FileMemory.setDictionary(languages, shell.fileURL, "langs")
        version += 1
        sourceSyntax = SyntaxDecorations(version: version, tokens: CodeHighlighter.shared.decorate(markdown: text, overrides: languages), issues: [])
    }

    // MARK: Links, images, PlantUML

    func open(_ url: URL) {
        if url.isFileURL, ["md", "markdown", "mdown", "mkd"].contains(url.pathExtension.lowercased()), let openDocument = shell.openDocument {
            openDocument(url)
        } else if ["http", "https", "mailto", "file"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
    }

    func loadImage(_ id: String, _ url: URL) {
        Task {
            switch await RemoteImage.load(url) {
            case .success(let dataURL): renderer.setImage(id, dataURL: dataURL, error: nil)
            case .failure: renderer.setImage(id, dataURL: nil, error: String(localized: "Couldn’t load the image."))
            }
        }
    }

    func renderPlantUML(_ index: Int, _ source: String, explicit: Bool) {
        let defaults = UserDefaults.standard
        var allowed = defaults.bool(forKey: Preferences.plantUMLConsentKey)
        let server = defaults.string(forKey: Preferences.plantUMLServerKey) ?? "https://www.plantuml.com/plantuml"
        if explicit && !allowed && PlantUML.localExecutable() == nil {
            let alert = NSAlert()
            alert.messageText = String(localized: "Send the diagram to the PlantUML server?")
            alert.informativeText = String(localized: "The diagram source is sent to \(server).")
            alert.addButton(withTitle: String(localized: "Send"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Always send diagrams to the server")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on { defaults.set(true, forKey: Preferences.plantUMLConsentKey) }
            allowed = true
        }
        Task {
            switch await PlantUML.render(source, allowServer: allowed, server: server) {
            case .svg(let svg): renderer.setPlantUML(index, svg: svg)
            case .failed(let message): renderer.setPlantUML(index, error: message)
            case .needsConsent: renderer.setPlantUML(index, consent: true)
            }
        }
    }

    // MARK: Views

    public func structuredView() -> some View { MarkdownRenderedView(model: self) }

    public func textView() -> some View { MarkdownSourcePane(model: self) }

    public func outlineView() -> some View { MarkdownTOCSidebar(model: self) }

    public func resultsView() -> some View { MarkdownResultsSidebar(model: self) }

    public func inspectorView() -> some View { EmptyView() }

    public func statusView() -> some View { MarkdownStatusBar(model: self) }
}
