import Foundation

public struct MergedLogFollower: LogFollowing {
    private var followers: [LogFollower]
    private var sources: [[LogEntry]]
    private var merged: [LogEntry]

    public init(urls: [URL], merged: [LogEntry]) {
        followers = urls.map { LogFollower(url: $0) }
        sources = urls.map { _ in [] }
        self.merged = merged
    }

    public mutating func readChanges() throws -> LogUpdate? {
        var hasChanges = false
        for index in followers.indices {
            guard let update = try followers[index].readChanges() else { continue }
            let kept = sources[index].lastIndex { $0.id < update.firstLine }.map { $0 + 1 } ?? 0
            sources[index].removeSubrange(kept...)
            sources[index] += LogEntry.entries(from: update.records, after: sources[index].last)
            hasChanges = true
        }
        guard hasChanges else { return nil }
        let entries = try MergedLogFollower.merge(sources)
        let kept = zip(merged, entries).prefix { $0.isSameLine(as: $1) }.count
        guard kept < max(merged.count, entries.count) else { return nil }
        merged = entries
        let added = Array(entries[kept...])
        return LogUpdate(
            firstLine: kept + 1,
            records: added.map(\.record),
            keptTextLength: entries[..<kept].reduce(0) { $0 + $1.record.rawText.utf8.count + 1 },
            text: String(decoding: LogExport(entries: added).data, as: UTF8.self),
            entries: added
        )
    }

    private static func merge(_ sources: [[LogEntry]]) throws -> [LogEntry] {
        try sources.enumerated().reduce(into: [LogEntry]()) { merged, next in
            let (source, entries) = next
            guard !entries.isEmpty else { return }
            if merged.isEmpty {
                merged = entries.enumerated().map { $0.element.placed(atLine: $0.offset + 1, source: source) }
            } else {
                merged = try LogMerge(merged, with: entries, source: source).entries
            }
        }
    }
}

private extension LogEntry {
    func isSameLine(as other: LogEntry) -> Bool {
        source == other.source && record.rawText == other.record.rawText
    }
}
