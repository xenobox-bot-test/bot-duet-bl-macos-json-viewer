public struct LogOverview: Hashable, Sendable {
    public enum Kind: Int, Hashable, Sendable, Comparable {
        case warning
        case error
        case fatal
        case marked

        public static func < (first: Kind, second: Kind) -> Bool {
            first.rawValue < second.rawValue
        }

        init?(_ level: LogLevel?) {
            switch level {
            case .warning:
                self = .warning
            case .error:
                self = .error
            case .fatal:
                self = .fatal
            case .trace, .debug, .info, nil:
                return nil
            }
        }
    }

    public struct Place: Hashable, Sendable {
        public let part: Int
        public let row: Int
        public let kind: Kind
    }

    public static let partCount = 300
    private static let reach = 3

    public let rowCount: Int
    public let places: [Place]

    public init(entries: [LogEntry], marks: Set<LogEntry.ID> = []) {
        rowCount = entries.count
        var places: [Place] = []
        for (row, entry) in entries.enumerated() where !entry.isContinuation || !marks.isEmpty {
            let isMarked = !marks.isEmpty && marks.contains(entry.id)
            guard let kind = isMarked ? Kind.marked : entry.isContinuation ? nil : Kind(entry.level) else { continue }
            let part = row * LogOverview.partCount / entries.count
            if let last = places.last, last.part == part {
                guard kind > last.kind else { continue }
                places.removeLast()
            }
            places.append(Place(part: part, row: row, kind: kind))
        }
        self.places = places
    }

    public func row(at position: Double) -> Int? {
        guard rowCount > 0 else { return nil }
        let position = min(max(position, 0), 1)
        let part = min(Int(position * Double(LogOverview.partCount)), LogOverview.partCount - 1)
        let nearest = places.min { abs($0.part - part) < abs($1.part - part) }
        if let nearest, abs(nearest.part - part) <= LogOverview.reach { return nearest.row }
        return min(Int(position * Double(rowCount)), rowCount - 1)
    }
}
