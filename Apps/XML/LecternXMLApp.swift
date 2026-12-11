import SwiftUI
import LecternUI

@main
struct LecternXMLApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: XMLFileDocument()) { file in
            ReaderWindow(data: file.document.data, fileURL: file.fileURL, family: .xml, write: { file.document.data = $0 }) { shell in
                SourceFormat(shell: shell)
            }
        }
        .commands { ReaderCommands(family: .xml) }

        Settings {
            LecternSettings(family: .xml)
        }
    }
}
