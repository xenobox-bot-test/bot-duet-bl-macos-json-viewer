import Foundation

public struct RotatedLogFollower: LogFollowing {
    private let source: Int
    private var follower: LogFollower
    private var earlierCount: Int
    private var earlierTextLength: Int
    private var current: [LogEntry]

    public init(url: URL, joined: [LogEntry], source: Int) {
        self.source = source
        follower = LogFollower(url: url)
        let start = joined.firstIndex { $0.source == source } ?? joined.count
        earlierCount = start
        earlierTextLength = RotatedLogFollower.textLength(of: joined[..<start])
        current = Array(joined[start...])
    }

    public mutating func readChanges() throws -> LogUpdate? {
        guard let update = try follower.readChanges() else { return nil }
        if update.restartsFile, let first = current.first, !(update.records.first?.rawText ?? "").hasPrefix(first.record.rawText) {
            earlierCount += current.count
            earlierTextLength += RotatedLogFollower.textLength(of: current[...])
            current = []
        }
        var kept = current.lastIndex { $0.id < update.firstLine }.map { $0 + 1 } ?? 0
        var added = LogEntry.entries(from: update.records, after: kept > 0 ? current[kept - 1] : nil)
        let unchanged = zip(current[kept...], added).prefix { $0.record.rawText == $1.record.rawText }.count
        guard kept + unchanged < max(current.count, kept + added.count) else { return nil }
        current.removeSubrange(kept...)
        current += added
        kept += unchanged
        added.removeFirst(unchanged)
        let firstLine = earlierCount + kept + 1
        let placed = added.enumerated().map { $0.element.placed(atLine: firstLine + $0.offset, source: source) }
        return LogUpdate(
            firstLine: firstLine,
            records: placed.map(\.record),
            keptTextLength: earlierTextLength + RotatedLogFollower.textLength(of: current[..<kept]),
            text: String(decoding: LogExport(entries: placed).data, as: UTF8.self),
            entries: placed
        )
    }

    private static func textLength(of entries: ArraySlice<LogEntry>) -> Int {
        entries.reduce(0) { $0 + $1.record.rawText.utf8.count + 1 }
    }
}
