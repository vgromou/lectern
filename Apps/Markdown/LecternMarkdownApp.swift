import SwiftUI
import LecternUI

@main
struct LecternMarkdownApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: MarkdownFileDocument()) { file in
            ReaderWindow(data: file.document.data, fileURL: file.fileURL, family: .markdown, write: { file.document.data = $0 }) { shell in
                MarkdownFormat(shell: shell)
            }
        }
        .commands { ReaderCommands(family: .markdown) }

        Settings {
            LecternSettings(family: .markdown)
        }
    }
}
