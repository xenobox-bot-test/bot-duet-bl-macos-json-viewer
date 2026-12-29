import AppKit
import SwiftUI

struct FolderSidebar: View {
    static let width: CGFloat = 240

    @Bindable var folder: FolderBrowser
    let tabs: DocumentTabs

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: folder.isArchive ? "doc.zipper" : "folder")
                    Text(verbatim: folder.url?.lastPathComponent ?? "")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.headline)
                .help(folder.url?.path ?? "")
                Spacer(minLength: 0)
                Toggle("Newest First", systemImage: "clock", isOn: $folder.showsNewestFirst)
                    .toggleStyle(.button)
                    .help("Newest First")
                if !folder.isArchive {
                    Button("Read Folder Again", systemImage: "arrow.clockwise", action: folder.read)
                        .help("Read Folder Again")
                }
                Button("Close Folder", systemImage: "xmark", action: folder.close)
                    .help("Close Folder")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            TextField("Filter files", text: $folder.filter)
                .textFieldStyle(.roundedBorder)
            files
        }
        .padding(8)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            folder.read()
        }
    }

    @ViewBuilder
    private var files: some View {
        let files = folder.files
        if let problem = folder.problem {
            message(problem)
        } else if folder.listing == nil {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if files.isEmpty {
            message(folder.filter.isEmpty ? localized("No JSON or log files in this folder") : localized("No files match"))
        } else {
            let shownURL = tabs.selected.fileURL?.standardizedFileURL
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(files) { file in
                        FolderFileRow(file: file, isShown: shownURL == file.url.standardizedFileURL, tabs: tabs)
                    }
                }
            }
            if folder.listing?.isCut == true {
                Text("There are more files than are listed here")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FolderFileRow: View {
    let file: FolderFile
    let isShown: Bool
    let tabs: DocumentTabs

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: file.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isShown ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .help(file.path)
        .contextMenu {
            Button("Open in New Tab", action: open)
            Button("Compare With the Shown Document") {
                let selected = tabs.selected
                Task { await selected.compare(with: file.url) }
            }
            .disabled(isShown || !tabs.selected.hasDocument)
            Button("Merge Into the Shown Log") {
                let selected = tabs.selected
                Task { await selected.merge(with: file.url) }
            }
            .disabled(isShown || tabs.selected.log == nil)
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
            Button("Copy File Path") { Clipboard.copy(file.url.path) }
        }
    }

    private var details: String {
        let size = Int64(file.size).formatted(.byteCount(style: .file))
        let modified = file.modified.formatted(date: .abbreviated, time: .shortened)
        return [file.folder, size, modified].compactMap { $0 }.joined(separator: " · ")
    }

    private func open() {
        Task { await tabs.open(file.url) }
    }
}
