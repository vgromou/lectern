import Foundation
import UniformTypeIdentifiers

/// A file next to the open document that the same app can read.
nonisolated public struct FolderFile: Identifiable, Hashable, Sendable {
    public var url: URL
    /// Parse problem summary for the sidebar badge ("error"), nil when the file is fine.
    public var isBroken: Bool
    /// Short kind label: JSON, JSONC, JSONL, YAML, XML, plist, RSS, SVG, MD.
    public var kind: String
    public var id: URL { url }
    public var name: String { url.lastPathComponent }
}

nonisolated public enum FolderFiles {
    static let extensions: [DocumentFamily: Set<String>] = [
        .json: ["json", "jsonc", "jsonl", "ndjson", "yml", "yaml"],
        .xml: ["xml", "plist", "rss", "atom", "svg", "xsd", "xsl", "xslt", "xhtml", "csproj", "resx", "storyboard", "xib", "entitlements"],
        .markdown: ["md", "markdown", "mdown", "mkd", "mkdn"],
    ]

    /// Readable files in the folder of `url`, sorted like Finder. Checking files for errors happens off the main thread.
    public static func list(near url: URL?, family: DocumentFamily) async -> [FolderFile] {
        guard let url else { return [] }
        let dir = url.deletingLastPathComponent()
        let exts = extensions[family] ?? []
        return await Task.detached(priority: .utility) {
            let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
            let files = items.filter { exts.contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            return files.prefix(200).map { f in
                let ext = f.pathExtension.lowercased()
                let size = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                var broken = false
                if size < 2_000_000, let data = try? Data(contentsOf: f) {
                    switch family {
                    case .json:
                        broken = !JSONParser.parse(bytes: [UInt8](data), fileName: f.lastPathComponent).isParsed
                    case .xml:
                        broken = !XMLSourceParser.parse(bytes: TextDecoding.load(data, xml: true).bytes).issues.isEmpty
                    case .markdown:
                        broken = false
                    }
                }
                return FolderFile(url: f, isBroken: broken, kind: kindLabel(ext))
            }
        }.value
    }

    static func kindLabel(_ ext: String) -> String {
        switch ext {
        case "jsonl", "ndjson": "JSONL"
        case "yml", "yaml": "YAML"
        case "md", "markdown", "mdown", "mkd", "mkdn": "MD"
        default: ext.uppercased()
        }
    }
}
