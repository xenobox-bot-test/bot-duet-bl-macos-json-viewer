import JSONViewerCore
import SwiftUI

extension TreeModel {
    func request(around path: TreePath) -> RecordedRequest? {
        RecordedRequest(around: path, in: outline.root)
    }
}

struct RecordingBannerRow: View {
    let model: DocumentModel

    var body: some View {
        if model.mode == .tree, let recording = model.jsonValue.flatMap(BrowserRecording.init) {
            RecordingBanner(recording: recording)
            Divider()
        }
    }
}

struct RecordingBanner: View {
    let recording: BrowserRecording
    @Environment(\.openText) private var openText

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "network")
                .foregroundStyle(.secondary)
            Text(RecordingBanner.summary(of: recording))
                .lineLimit(1)
            Spacer()
            if let openText {
                Button("Show Requests as Table") {
                    let recording = recording
                    Task { openText(await RecordingBanner.text(of: recording), as: .table) }
                }
                .help("List the address, status, time and size of every request in a new tab")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.12))
    }

    static func summary(of recording: BrowserRecording) -> String {
        localized("Browser recording: \(recording.requestCount) requests, \(recording.failedCount) failed")
    }

    static func text(of recording: BrowserRecording) async -> String {
        await Task.detached { JSONFormatter().string(from: recording.requestList) + "\n" }.value
    }
}
