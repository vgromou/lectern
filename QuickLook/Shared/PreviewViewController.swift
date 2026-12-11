import Cocoa
import QuickLookUI
import SwiftUI
import LecternUI

/// Quick Look preview: the app's readable view in a compact layout (LecternUI `QuickLookPreview`).
final class PreviewViewController: NSViewController, QLPreviewingController {

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 680))
        preferredContentSize = NSSize(width: 900, height: 680)
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let data = try Data(contentsOf: url)
        let host = NSHostingView(rootView: QuickLookPreview.view(data: data, url: url, family: PreviewTarget.family))
        host.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.topAnchor.constraint(equalTo: view.topAnchor),
            host.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}
