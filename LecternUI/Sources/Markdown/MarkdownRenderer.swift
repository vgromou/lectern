import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// One search hit in the rendered document.
public struct RenderedHit: Hashable, Sendable {
    public var section: String?
    public var title: String
    public var before: String
    public var hit: String
    public var after: String
}

/// Options for one render of the document.
struct RenderOptions {
    var features: [String]
    var dialect: String
    var fontSize: Int
    var wide: Bool
    var baseURL: String?
    var remoteImages: Bool
    var languages: [String: String]
    var headings: [[String: Any]]
    var topInset: Double
    var bottomInset: Double
    var scrollTo: String?
}

/// The Markdown renderer page: a `WebPage` that loads the bundled markdown-it renderer from the
/// `lectern:` scheme and talks to Swift through a script message handler. No network access:
/// remote images and the PlantUML server go through Swift, only after the reader allows them.
@Observable @MainActor
public final class MarkdownRenderer {
    public let page: WebPage
    public private(set) var isReady = false
    /// Heading in view at the top of the page.
    public internal(set) var activeHeading: String?
    /// Last rendered document version (bumps after every render).
    public private(set) var renderCount = 0
    /// True while an input inside the page (the language search) has focus.
    public private(set) var pageInputFocused = false

    @ObservationIgnored var onCopy: ((String) -> Void)?
    @ObservationIgnored var onLanguage: ((String, String?) -> Void)?
    @ObservationIgnored var onOpen: ((URL) -> Void)?
    @ObservationIgnored var onPlantUML: ((Int, String, Bool) -> Void)?
    @ObservationIgnored var onImage: ((String, URL) -> Void)?

    @ObservationIgnored private let proxy = MessageProxy()
    @ObservationIgnored private var pending: (String, RenderOptions)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var renderTask: Task<Void, Never>?

    public init() {
        var config = WebPage.Configuration()
        if let scheme = URLScheme("lectern") {
            config.urlSchemeHandlers[scheme] = LecternSchemeHandler()
        }
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(proxy, name: "lectern")
        page = WebPage(configuration: config, navigationDecider: RendererNavigation())
        proxy.handler = { [weak self] body in self?.received(body) }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await _ in self.page.load(URLRequest(url: URL(string: "lectern://app/render.html")!)) {}
            } catch {
                return
            }
        }
    }

    private func received(_ body: [String: Any]) {
        switch body["type"] as? String {
        case "ready":
            isReady = true
            if let (text, options) = pending {
                pending = nil
                render(text, options)
            }
        case "active":
            let id = body["id"] as? String
            if id != activeHeading { activeHeading = id }
        case "copy":
            if let text = body["text"] as? String { onCopy?(text) }
        case "lang":
            if let key = body["key"] as? String {
                let lang = body["lang"] as? String
                onLanguage?(key, (lang?.isEmpty ?? true) ? nil : lang)
            }
        case "open":
            if let s = body["url"] as? String, let url = URL(string: s) { onOpen?(Self.resolve(url)) }
        case "plantuml", "plantumlServer":
            if let i = body["index"] as? Int, let src = body["source"] as? String {
                onPlantUML?(i, src, body["type"] as? String == "plantumlServer")
            }
        case "image":
            if let id = body["id"] as? String, let s = body["src"] as? String, let url = URL(string: s) { onImage?(id, url) }
        case "inputFocus":
            pageInputFocused = body["on"] as? Bool ?? false
        default:
            break
        }
    }

    /// `lectern://file/path` links point at local files.
    static func resolve(_ url: URL) -> URL {
        if url.scheme == "lectern", url.host() == "file" {
            return URL(fileURLWithPath: url.path(percentEncoded: false))
        }
        return url
    }

    /// Base URL for relative images: `lectern://file/<folder>/`.
    static func baseURL(for file: URL?) -> String? {
        guard let dir = file?.deletingLastPathComponent() else { return nil }
        var c = URLComponents()
        c.scheme = "lectern"
        c.host = "file"
        c.path = dir.path(percentEncoded: false).hasSuffix("/") ? dir.path(percentEncoded: false) : dir.path(percentEncoded: false) + "/"
        return c.url?.absoluteString
    }

    func render(_ text: String, _ options: RenderOptions) {
        guard isReady else {
            pending = (text, options)
            return
        }
        renderTask?.cancel()
        var opts: [String: Any] = [
            "features": options.features,
            "dialect": options.dialect,
            "fontSize": options.fontSize,
            "wide": options.wide,
            "remoteImages": options.remoteImages,
            "langs": options.languages,
            "headings": options.headings,
            "topInset": options.topInset,
            "bottomInset": options.bottomInset,
            "strings": Self.strings,
        ]
        if let b = options.baseURL { opts["base"] = b }
        if let s = options.scrollTo { opts["scrollTo"] = s }
        renderTask = Task {
            _ = try? await page.callJavaScript("return window.lectern.render(text, opts)", arguments: ["text": text, "opts": opts])
            renderCount += 1
        }
    }

    @discardableResult
    func call(_ body: String, _ arguments: [String: Any] = [:]) async -> Any? {
        guard isReady else { return nil }
        return try? await page.callJavaScript(body, arguments: arguments)
    }

    func run(_ body: String, _ arguments: [String: Any] = [:]) {
        guard isReady else { return }
        Task { _ = try? await page.callJavaScript(body, arguments: arguments) }
    }

    /// Waits for the current render (tests and the first search after open).
    func settle() async {
        while !isReady || pending != nil { try? await Task.sleep(for: .milliseconds(20)) }
        await renderTask?.value
    }

    /// Searches the rendered text and code; returns hits in document order and counts per heading id.
    func search(_ query: String) async -> (hits: [RenderedHit], count: Int, sections: [String: Int]) {
        await settle()
        guard let r = await call("return window.lectern.search(q)", ["q": query]) as? [String: Any] else { return ([], 0, [:]) }
        let count = (r["count"] as? Int) ?? 0
        let sections = (r["sections"] as? [String: Int]) ?? [:]
        let hits = ((r["results"] as? [[String: Any]]) ?? []).map {
            RenderedHit(section: $0["section"] as? String, title: $0["title"] as? String ?? "",
                        before: $0["before"] as? String ?? "", hit: $0["hit"] as? String ?? "", after: $0["after"] as? String ?? "")
        }
        return (hits, count, sections)
    }

    func setCurrent(_ i: Int) { run("window.lectern.setCurrent(i)", ["i": i]) }
    func clearSearch() { run("window.lectern.clearSearch()") }
    func scrollTo(_ id: String) { run("window.lectern.scrollTo(id)", ["id": id]) }
    func setFontSize(_ px: Int) { run("window.lectern.setFontSize(px)", ["px": px]) }
    func setWide(_ on: Bool) { run("window.lectern.setWide(on)", ["on": on]) }
    /// Space the window's glass overlays take; kept so every render scrolls headings clear of them.
    private(set) var insets: (top: Double, bottom: Double) = (0, 0)
    func setInsets(top: Double, bottom: Double) {
        insets = (top, bottom)
        run("window.lectern.setInsets(t, b)", ["t": top, "b": bottom])
    }
    func setPlantUML(_ index: Int, svg: String? = nil, error: String? = nil, consent: Bool = false) {
        var r: [String: Any] = [:]
        if let svg { r["svg"] = svg }
        if let error { r["error"] = error }
        if consent { r["consent"] = true }
        run("window.lectern.setPlantUML(i, r)", ["i": index, "r": r])
    }
    func setImage(_ id: String, dataURL: String?, error: String?) {
        var r: [String: Any] = [:]
        if let dataURL { r["data"] = dataURL }
        if let error { r["error"] = error }
        run("window.lectern.setImage(id, r)", ["id": id, "r": r])
    }

    func plainText() async -> String? { await call("return window.lectern.plainText()") as? String }
    func html() async -> String? { await call("return window.lectern.html()") as? String }
    func diagramStates() async -> [[String: Any]] { (await call("return window.lectern.diagramStates()") as? [[String: Any]]) ?? [] }

    /// Texts used inside the page, localized on the Swift side.
    static var strings: [String: Any] {
        [
            "auto": String(localized: "auto", comment: "Badge on a code block whose language was detected"),
            "autoTip": String(localized: "The language isn’t set in the markup and was detected automatically"),
            "manual": String(localized: "manual", comment: "Badge on a code block whose language was picked by hand"),
            "manualTip": String(localized: "Language chosen by hand"),
            "diagram": String(localized: "Diagram"),
            "formula": String(localized: "Formula"),
            "code": String(localized: "Code"),
            "copy": String(localized: "Copy"),
            "copied": String(localized: "Copied"),
            "copyCode": String(localized: "Copy Code"),
            "changeLanguage": String(localized: "Change Language"),
            "findLanguage": String(localized: "Find a Language"),
            "autoDetect": String(localized: "Detect Automatically"),
            "plainText": String(localized: "Plain Text"),
            "latex": String(localized: "LaTeX (math)"),
            "rendering": String(localized: "Rendering diagram…"),
            "diagramFailed": String(localized: "Couldn’t render the diagram; the source is in the Code tab."),
            "plantumlLocal": String(localized: "PlantUML isn’t installed, so the source is shown."),
            "plantumlServer": String(localized: "Render on Server…"),
            "loadImage": String(localized: "Load Image from %@"),
            "loading": String(localized: "Loading…"),
            "imageFailed": String(localized: "Couldn’t load the image."),
            "openInBrowser": String(localized: "Open in Browser"),
            "spoiler": String(localized: "Spoiler: click to show"),
            "wikiLink": String(localized: "Wiki link"),
            "issue": String(localized: "Issue"),
            "details": String(localized: "Details"),
            "alerts": [
                "note": String(localized: "Note"),
                "tip": String(localized: "Tip"),
                "important": String(localized: "Important"),
                "warning": String(localized: "Warning"),
                "caution": String(localized: "Caution"),
            ],
        ]
    }
}

/// Receives `webkit.messageHandlers.lectern.postMessage(…)` calls.
final class MessageProxy: NSObject, WKScriptMessageHandler {
    var handler: (([String: Any]) -> Void)?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        handler?(body)
    }
}

/// Keeps the page on the renderer: links are handled in the page script and opened by Swift.
struct RendererNavigation: WebPage.NavigationDeciding {
    func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        let url = action.request.url
        if url?.scheme == "lectern", url?.host() == "app" { return .allow }
        if url?.scheme == "about" { return .allow }
        return .cancel
    }
}

/// Serves the bundled renderer (`lectern://app/…`) and local images next to the document (`lectern://file/…`).
struct LecternSchemeHandler: URLSchemeHandler {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "heif", "bmp", "tif", "tiff", "ico", "avif"]

    func reply(for request: URLRequest) -> AsyncThrowingStream<URLSchemeTaskResult, any Error> {
        AsyncThrowingStream { continuation in
            guard let url = request.url else {
                continuation.finish(throwing: URLError(.badURL))
                return
            }
            let fileURL: URL?
            switch url.host() {
            case "app":
                let rel = url.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                fileURL = LecternSchemeHandler.webRoot?.appending(path: rel).standardizedFileURL
                if let f = fileURL, let root = LecternSchemeHandler.webRoot?.standardizedFileURL, !f.path.hasPrefix(root.path) {
                    continuation.finish(throwing: URLError(.noPermissionsToReadFile))
                    return
                }
            case "file":
                let f = URL(fileURLWithPath: url.path(percentEncoded: false))
                fileURL = LecternSchemeHandler.imageExtensions.contains(f.pathExtension.lowercased()) ? f : nil
            default:
                fileURL = nil
            }
            guard let fileURL, let data = try? Data(contentsOf: fileURL) else {
                continuation.finish(throwing: URLError(.fileDoesNotExist))
                return
            }
            let mime = UTType(filenameExtension: fileURL.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "*"])
                ?? URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil)
            continuation.yield(.response(response))
            continuation.yield(.data(data))
            continuation.finish()
        }
    }

    nonisolated static var webRoot: URL? {
        Bundle(for: LecternUIBundle.self).url(forResource: "Web", withExtension: nil)
    }
}
