import JSONViewerCore
import SwiftUI

struct LogBaseline: Equatable {
    let name: String
    let patterns: Set<LogPattern>
}

extension LogModel {
    func hideLines(alsoIn entries: [LogEntry], named name: String) async {
        let patterns = await Task.detached(priority: .userInitiated) { LogPattern.patterns(of: entries) }.value
        baseline = LogBaseline(name: name, patterns: patterns)
    }
}

struct LogBaselineMenu: View {
    let log: LogModel
    let otherLogs: [DocumentModel]

    var body: some View {
        Menu("Hide Lines Also In") {
            ForEach(otherLogs) { other in
                Button(other.title) {
                    guard let entries = other.log?.entries else { return }
                    Task { await log.hideLines(alsoIn: entries, named: other.title) }
                }
            }
        }
    }
}

struct LogBaselineBar: View {
    let log: LogModel
    let baseline: LogBaseline

    var body: some View {
        HStack(spacing: 6) {
            Text("Hiding lines like those in \(baseline.name)")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Show Them Again") { log.baseline = nil }
            Spacer(minLength: 0)
        }
    }
}
