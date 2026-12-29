import AppKit
import JSONViewerCore
import SwiftUI

struct AwaitedLine: Equatable {
    let matcher: KeywordMatcher
    var foundLine: LogEntry.ID?

    @MainActor
    static func announce() {
        NSSound.beep()
        NSApplication.shared.requestUserAttention(.criticalRequest)
    }
}

extension LogModel {
    func awaitKeyword() {
        let query = keyword.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        awaited = AwaitedLine(matcher: KeywordMatcher(query))
        keyword = ""
    }

    func awaitedLines(from firstLine: LogEntry.ID) -> [LogEntry.ID] {
        guard let awaited, awaited.foundLine == nil else { return [] }
        return entries[LogModel.count(of: entries, before: firstLine)...]
            .filter { awaited.matcher.matches($0.record.rawText) }
            .map(\.id)
    }

    func findAwaitedLine(from firstLine: LogEntry.ID, knownCount: Int) -> Bool {
        let lines = awaitedLines(from: firstLine)
        guard lines.count > knownCount, let line = lines.last else { return false }
        awaited?.foundLine = line
        return true
    }
}

struct AwaitedLineBar: View {
    let log: LogModel
    let awaited: AwaitedLine
    let isFollowing: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: awaited.foundLine == nil ? "bell" : "bell.fill")
                .foregroundStyle(awaited.foundLine == nil ? Color.secondary : .orange)
                .accessibilityHidden(true)
            if let line = awaited.foundLine {
                Text("\(shownQuery) appeared in line \(line)")
                    .lineLimit(1)
                Button("Show Line") { Task { await log.showMark(line) } }
            } else {
                Text("Waiting for \(shownQuery)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !isFollowing {
                    Text("Turn on Follow to read new lines")
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
            Button("Stop Waiting", systemImage: "xmark.circle.fill") { log.awaited = nil }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .help("Stop waiting for this text")
            Spacer(minLength: 0)
        }
    }

    private var shownQuery: String {
        String(awaited.matcher.query.prefix(60))
    }
}
