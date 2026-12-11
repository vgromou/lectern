import SwiftUI
import LecternUI

@main
struct LecternJSONApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: JSONFileDocument()) { file in
            DocumentPlaceholderView(title: file.fileURL?.lastPathComponent ?? "Untitled", byteCount: file.document.data.count)
        }
    }
}
