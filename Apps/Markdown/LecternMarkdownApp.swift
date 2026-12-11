import SwiftUI
import LecternUI

@main
struct LecternMarkdownApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: MarkdownFileDocument()) { file in
            DocumentPlaceholderView(title: file.fileURL?.lastPathComponent ?? "Untitled", byteCount: file.document.data.count)
        }
    }
}
