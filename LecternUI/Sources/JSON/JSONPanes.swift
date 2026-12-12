import SwiftUI
import AppKit

// MARK: Text pane

/// Text view: folded pretty JSON (folds shared with the tree), the raw file, or the raw text with errors.
struct JSONTextPane: View {
    let model: JSONFormat

    var body: some View {
        let shell = model.shell
        if model.isYAML, let map = model.yamlTextMap() {
            // YAML: the source as written, with the selected nodes' lines marked; a click selects the line's node.
            let selected = IndexSet(model.selection.compactMap { model.yamlLine($0) })
            SourceTextView(
                text: shell.buffer.text, fontSize: shell.fontSize, syntax: model.rawDecorations,
                search: model.textSearch, reveal: shell.reveal, selectedLines: selected,
                onClickLine: { line, flags in
                    guard line < map.lineNode.count else { return }
                    let id = map.lineNode[line]
                    if flags.contains(.command) {
                        if model.selection.contains(id) { model.selection.remove(id) } else { model.selection.insert(id) }
                    } else {
                        model.selection = [id]
                    }
                    model.focus = id
                })
        } else if model.structuredAvailable && !model.rawText, let m = model.textModel() {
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
                    guard line < m.lineNode.count else { return }
                    let id = m.lineNode[line]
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

/// Bottom overlays: format menu, date switch, path bar.
struct JSONStatusBar: View {
    let model: JSONFormat

    var formatLabel: String {
        let mode = model.doc?.mode.displayName ?? "JSON"
        return model.choice == .auto ? String(localized: "Format: \(mode) (auto)") : String(localized: "Format: \(mode)")
    }

    var formatNote: String {
        guard model.choice == .auto else { return String(localized: "Format chosen manually for this file.") }
        switch model.autoMode {
        case .jsonc: return String(localized: "Auto: the file has comments or trailing commas, so it opened as JSONC.")
        case .jsonLines: return String(localized: "Auto: one JSON value per line, so it opened as JSON Lines.")
        case .yaml: return String(localized: "Auto: the file name ends in .yaml or .yml, so it opened as YAML.")
        default: return String(localized: "Auto: strict JSON, RFC 8259.")
        }
    }

    var body: some View {
        @Bindable var shell = model.shell
        HStack(alignment: .bottom, spacing: 8) {
            FormatMenuCapsule(
                label: formatLabel,
                note: formatNote,
                choices: [
                    (JSONFormatChoice.auto, String(localized: "Auto"), model.autoMode.displayName),
                    (.json, "JSON", fit(.json, String(localized: "strict"))),
                    (.jsonc, "JSONC", fit(.jsonc, String(localized: "comments, trailing commas"))),
                    (.jsonLines, "JSON Lines", fit(.jsonLines, String(localized: "one value per line"))),
                    (.yaml, "YAML", fit(.yaml, String(localized: "indentation, anchors, several documents"))),
                ],
                selection: model.choice,
                disabled: model.unfitChoices,
                pick: { model.setChoice($0) })
            if model.hasDates && model.structuredAvailable {
                DateModeSwitch(mode: $shell.dateMode)
            }
            Spacer(minLength: 8)
            if model.structuredAvailable {
                PathBar(
                    crumbs: crumbs, prefix: prefix,
                    formats: JSONPathFormat.allCases.map { f in (f, f.displayName, samplePath(f)) },
                    selected: model.pathFormat,
                    select: { model.select($0) },
                    copy: { model.perform(.copyPath) },
                    pickFormat: { model.setPathFormat($0) })
                .layoutPriority(1)
            }
        }
    }

    /// The note under a format in the menu, or why it is disabled.
    func fit(_ c: JSONFormatChoice, _ note: String) -> String {
        model.unfitChoices.contains(c) ? String(localized: "doesn’t read this file", comment: "Disabled format in the JSON format menu") : note
    }

    func samplePath(_ f: JSONPathFormat) -> String {
        guard let doc = model.doc, let id = model.focus, id < doc.nodeCount else { return "" }
        return f.format(doc.path(id))
    }

    var prefix: String? {
        model.selection.count > 1 ? String(localized: "\(model.selection.count) selected ·") : nil
    }

    var crumbs: [PathCrumb] {
        guard let doc = model.doc, let id = model.focus, id < doc.nodeCount else { return [] }
        var chain: [Int] = []
        var cur: Int? = id
        while let c = cur, doc.parent(c) != nil { chain.append(c); cur = doc.parent(c) }
        chain.reverse()
        let pieces = model.pathFormat.pieces(doc.path(id))
        // pieces may start with a root piece ("$", "data"); align from the end.
        let offset = pieces.count - chain.count
        var out: [PathCrumb] = []
        if offset == 1, let root = doc.root, !pieces[0].isEmpty { out.append(PathCrumb(id: root, title: pieces[0])) }
        for (i, c) in chain.enumerated() {
            let p = i + offset
            out.append(PathCrumb(id: c, title: p >= 0 && p < pieces.count ? pieces[p] : doc.keyText(c), help: model.pathString(c)))
        }
        return out
    }
}
