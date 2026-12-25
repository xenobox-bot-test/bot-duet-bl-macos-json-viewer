public struct LogGroup: Hashable, Identifiable, Sendable {
    public let pattern: LogPattern
    public internal(set) var lines: [LogEntry.ID]

    public var id: LogPattern {
        pattern
    }
}

public struct LogGrouping: Sendable {
    private var groups: [LogGroup] = []
    private var indexes: [LogPattern: Int] = [:]

    public init(entries: [LogEntry] = []) {
        add(entries)
    }

    public var count: Int {
        groups.count
    }

    public var ranked: [LogGroup] {
        groups.filter { !$0.lines.isEmpty }.sorted { left, right in
            left.lines.count == right.lines.count
                ? left.lines[0] < right.lines[0]
                : left.lines.count > right.lines.count
        }
    }

    public mutating func add(_ entries: [LogEntry]) {
        for entry in entries where !entry.isContinuation {
            let pattern = LogPattern(of: entry)
            if let index = indexes[pattern] {
                groups[index].lines.append(entry.id)
            } else {
                indexes[pattern] = groups.count
                groups.append(LogGroup(pattern: pattern, lines: [entry.id]))
            }
        }
    }

    public mutating func remove(_ entries: [LogEntry]) {
        guard let firstLine = entries.first?.id else { return }
        for pattern in Set(entries.lazy.filter { !$0.isContinuation }.map(LogPattern.init(of:))) {
            guard let index = indexes[pattern] else { continue }
            while let last = groups[index].lines.last, last >= firstLine { groups[index].lines.removeLast() }
        }
    }
}
