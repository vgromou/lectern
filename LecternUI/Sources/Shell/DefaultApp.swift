import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Whether this app opens its main file type on double-click, and asking macOS to make it so.
/// For XML another installed app (Xcode) often already claims `public.xml`, so Lectern XML asks once.
@MainActor enum DefaultApp {
    static let askedKey = "askedToBeDefaultApp"

    /// The types the app offers to open by default. Property lists and SVG are left to their usual apps.
    static func types(_ family: DocumentFamily) -> [UTType] {
        switch family {
        case .markdown: [.lecternMarkdown]
        case .json: [.json]
        case .xml: [.xml]
        }
    }

    static func typeName(_ family: DocumentFamily) -> String {
        switch family {
        case .markdown: "Markdown"
        case .json: "JSON"
        case .xml: "XML"
        }
    }

    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ProcessInfo.processInfo.processName
    }

    /// The app that opens the family's main type now, if it is not this one.
    static func otherHandler(_ family: DocumentFamily) -> String? {
        guard let type = types(family).first,
              let url = NSWorkspace.shared.urlForApplication(toOpen: type),
              Bundle(url: url)?.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func isDefault(_ family: DocumentFamily) -> Bool { otherHandler(family) == nil }

    /// Asks macOS to open the family's types with this app; macOS confirms with the user.
    static func makeDefault(_ family: DocumentFamily) async -> Bool {
        for type in types(family) {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type)
            } catch {
                return false
            }
        }
        return true
    }

    /// Once per app: when another app opens the main type, offer to take it over.
    static func offerOnce(_ family: DocumentFamily, in window: NSWindow) {
        guard Bundle.main.bundleURL.pathExtension == "app",
              !UserDefaults.standard.bool(forKey: askedKey),
              let other = otherHandler(family) else { return }
        UserDefaults.standard.set(true, forKey: askedKey)
        let alert = NSAlert()
        alert.messageText = String(localized: "Open \(typeName(family)) files with \(appName)?")
        alert.informativeText = String(localized: "They open in \(other) now. You can change this later in Settings.")
        alert.addButton(withTitle: String(localized: "Use \(appName)"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor in
                let ok = await makeDefault(family)
                if !ok { NSSound.beep() }
            }
        }
    }
}

/// Settings row: which app opens the family's files, with a button to make it this one.
struct DefaultAppSection: View {
    let family: DocumentFamily
    @State private var other: String?
    @State private var failed = false

    var body: some View {
        Section {
            LabeledContent(String(localized: "Opens \(DefaultApp.typeName(family)) files")) {
                if let other {
                    HStack {
                        Text(other).foregroundStyle(.secondary)
                        Button(String(localized: "Use \(DefaultApp.appName)")) {
                            Task { await takeOver() }
                        }
                    }
                } else {
                    Text(DefaultApp.appName).foregroundStyle(.secondary)
                }
            }
        } footer: {
            if failed {
                Text(String(localized: "macOS did not change the default app."))
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { other = DefaultApp.otherHandler(family) }
    }

    private func takeOver() async {
        let ok = await DefaultApp.makeDefault(family)
        failed = !ok
        other = DefaultApp.otherHandler(family)
    }
}
