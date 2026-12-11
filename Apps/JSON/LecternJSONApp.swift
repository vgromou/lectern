import SwiftUI
import LecternUI

@main
struct LecternJSONApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: JSONFileDocument()) { file in
            ReaderWindow(data: file.document.data, fileURL: file.fileURL, family: .json, write: { file.document.data = $0 }) { shell in
                SourceFormat(shell: shell)
            }
        }
        .commands { ReaderCommands(family: .json) }

        Settings {
            LecternSettings(family: .json)
        }
    }
}
