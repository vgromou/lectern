import SwiftUI
import LecternUI

@main
struct LecternXMLApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: XMLFileDocument()) { file in
            DocumentPlaceholderView(title: file.fileURL?.lastPathComponent ?? "Untitled", byteCount: file.document.data.count)
        }
    }
}
