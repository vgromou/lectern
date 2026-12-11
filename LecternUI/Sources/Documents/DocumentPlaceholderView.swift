import SwiftUI

/// Temporary content for the skeleton stage: shows the file name and size.
public struct DocumentPlaceholderView: View {
    let title: String
    let byteCount: Int

    public init(title: String, byteCount: Int) {
        self.title = title
        self.byteCount = byteCount
    }

    public var body: some View {
        ContentUnavailableView(title, systemImage: "doc.text", description: Text(ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)))
            .frame(minWidth: 640, minHeight: 420)
    }
}
