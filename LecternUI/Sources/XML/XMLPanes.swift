import SwiftUI
import AppKit

// MARK: Text pane

/// Text view: pretty XML with folds shared with the tree, or the file as written (property lists, broken files).
struct XMLTextPane: View {
    let model: XMLFormat

    var body: some View {
        let shell = model.shell
        if model.structuredAvailable && !model.rawText, let m = model.textModel() {
            let selected = IndexSet(model.selection.compactMap { m.nodeLine[$0] })
            SourceTextView(
                text: m.text, fontSize: shell.fontSize,
                syntax: SyntaxDecorations(version: m.text.hashValue, tokens: m.tokens),
                search: model.textSearch, reveal: shell.reveal,
                lineNumbers: m.lineNumbers, folds: m.folds, selectedLines: selected,
                onToggleFold: { line, recursive in
                    guard line < m.lineNode.count else { return }
                    model.toggle(m.lineNode[line], recursive: recursive)
                },
                onClickLine: { line, flags in
                    guard line < m.lineNode.count, let tree = model.tree else { return }
                    let id = m.lineNode[line]
                    guard id != tree.root else { return }
                    if flags.contains(.command) {
                        if model.selection.contains(id) { model.selection.remove(id) } else { model.selection.insert(id) }
                    } else {
                        model.selection = [id]
                    }
                    model.focus = id
                })
        } else {
            SourceTextView(
                text: shell.buffer.text, fontSize: shell.fontSize, syntax: model.rawDecorations,
                search: model.textSearch, reveal: shell.reveal)
        }
    }
}

// MARK: Status bar

extension XMLPathFormat {
    var displayName: String {
        switch self {
        case .xpath: "XPath"
        case .xpathIndexed: String(localized: "XPath with Indexes")
        case .css: String(localized: "CSS Selector")
        case .plistBuddy: "PlistBuddy"
        case .keyPath: String(localized: "Key Path")
        case .swift: "Swift"
        }
    }
}

/// Bottom overlays: format menu, date switch, path bar.
struct XMLStatusBar: View {
    let model: XMLFormat

    var declText: String {
        guard let d = model.tree?.declaration else { return "XML · UTF-8" }
        return "XML \(d.version ?? "1.0") · \(d.encoding ?? "UTF-8")"
    }

    var formatLabel: String {
        let base = model.isPlist ? "Property List" : declText
        return model.choice == .auto ? String(localized: "\(base) (auto)", comment: "Format capsule, e.g. XML 1.0 · UTF-8 (auto)") : base
    }

    var formatNote: String {
        if let tree = model.tree, !tree.isParsed {
            return String(localized: "The file isn’t parsed: \(tree.issues.count) errors.")
        }
        guard model.choice == .auto else { return String(localized: "Format chosen manually for this file.") }
        if model.isPlist { return String(localized: "Auto: the root is <plist>, so it shows as dictionaries and arrays.") }
        if let d = model.tree?.declaration {
            return String(localized: "Auto: declared as <?xml version=\"\(d.version ?? "1.0")\" encoding=\"\(d.encoding ?? "UTF-8")\"?>.")
        }
        return String(localized: "Auto: no <?xml?> declaration, read as UTF-8.")
    }

    var body: some View {
        @Bindable var shell = model.shell
        let hasPlist = model.tree?.hasPlistRoot ?? false
        HStack(alignment: .bottom, spacing: 8) {
            FormatMenuCapsule(
                label: formatLabel,
                note: formatNote,
                choices: [
                    (XMLFormatChoice.auto, String(localized: "Auto"), hasPlist ? "Property List" : "XML"),
                    (.xml, "XML", String(localized: "elements and attributes")),
                    (.plist, "Property List", hasPlist ? String(localized: "dictionaries and arrays") : String(localized: "no <plist> root")),
                ],
                selection: model.choice,
                disabled: hasPlist ? [] : [.plist],
                pick: { model.setChoice($0) })
            if model.hasDates && model.structuredAvailable {
                DateModeSwitch(mode: $shell.dateMode)
            }
            Spacer(minLength: 8)
            if model.structuredAvailable {
                PathBar(
                    crumbs: crumbs, prefix: prefix,
                    formats: (model.isPlist ? XMLPathFormat.plistFormats : XMLPathFormat.xmlFormats).map { f in (f, f.displayName, samplePath(f)) },
                    selected: model.pathFormat,
                    select: { model.select($0) },
                    copy: { _ = model.perform(.copyPath) },
                    pickFormat: { model.setPathFormat($0) })
                .layoutPriority(1)
            }
        }
    }

    func samplePath(_ f: XMLPathFormat) -> String {
        guard let tree = model.tree, let id = model.focus, id < tree.nodeCount else { return "" }
        return f.format(tree.path(id))
    }

    var prefix: String? {
        model.selection.count > 1 ? String(localized: "\(model.selection.count) selected ·") : nil
    }

    var crumbs: [PathCrumb] {
        guard let tree = model.tree, let id = model.focus, id < tree.nodeCount else { return [] }
        var chain: [Int] = []
        var cur: Int? = id
        while let c = cur, c != tree.root { chain.append(c); cur = tree.parent(c) }
        chain.reverse()
        let pieces = model.pathFormat.pieces(tree.path(id))
        let offset = pieces.count - chain.count
        return chain.enumerated().map { i, c in
            let p = i + offset
            let raw = p >= 0 && p < pieces.count ? pieces[p] : tree.displayName(c)
            let title = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/:. >")).isEmpty ? tree.displayName(c) : Self.crumbTitle(raw)
            return PathCrumb(id: c, title: title, help: model.pathString(c))
        }
    }

    /// "/item[2]" → "item[2]", " > item" → "item", ":Root" → "Root".
    static func crumbTitle(_ piece: String) -> String {
        var s = piece
        if s.hasPrefix(" > ") { s = String(s.dropFirst(3)) }
        if s.hasPrefix("/") || s.hasPrefix(":") || s.hasPrefix(".") { s = String(s.dropFirst()) }
        return s
    }
}
