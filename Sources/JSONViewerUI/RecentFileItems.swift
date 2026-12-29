import SwiftUI

struct RecentFileItems: View {
    let recentFiles: RecentFiles
    let onOpen: (URL) -> Void

    var body: some View {
        ForEach(recentFiles.urls, id: \.self) { url in
            Button(recentFiles.title(for: url)) { onOpen(url) }
        }
        Divider()
        Button("Clear Menu", action: recentFiles.clear)
    }
}

struct RecentFileList: View {
    static let limit = 5

    let recentFiles: RecentFiles
    let onOpen: (URL) -> Void

    var body: some View {
        VStack(spacing: 4) {
            Text("Recent files")
                .font(.callout)
                .foregroundStyle(.secondary)
            ForEach(recentFiles.urls.prefix(Self.limit), id: \.self) { url in
                Button(recentFiles.title(for: url), systemImage: url.hasDirectoryPath ? "folder" : "doc.text") { onOpen(url) }
                    .buttonStyle(.link)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(url.path)
            }
        }
        .frame(maxWidth: 420)
    }
}

public struct RecentFileCommands: Commands {
    private let recentFiles: RecentFiles
    @FocusedValue(DocumentTabs.self) private var tabs: DocumentTabs?

    public init(recentFiles: RecentFiles) {
        self.recentFiles = recentFiles
    }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Menu("Open Recent") {
                RecentFileItems(recentFiles: recentFiles) { url in
                    guard let tabs else { return }
                    Task { await tabs.open(url) }
                }
            }
            .disabled(tabs == nil || recentFiles.urls.isEmpty)
        }
    }
}
