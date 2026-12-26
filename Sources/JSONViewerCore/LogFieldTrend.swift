import Foundation

public struct LogFieldTrend: Sendable {
    public struct Bar: Hashable, Sendable {
        public let count: Int
        public let median: Double
        public let maximum: Double
    }

    public let timeline: LogTimeline
    public let bars: [Bar?]

    public init?(of field: LogField, in entries: [LogEntry]) {
        var found: [LogEntry] = []
        var amounts: [Double] = []
        for entry in entries {
            guard case .number(let number)? = field.value(in: entry), let amount = number.doubleValue,
                  amount.isFinite else { continue }
            found.append(entry)
            amounts.append(amount)
        }
        guard let timeline = LogTimeline(entries: found), timeline.bars.count > 1 else { return nil }
        var parts = Array(repeating: [Double](), count: timeline.bars.count)
        for (entry, amount) in zip(found, amounts) {
            if let index = timeline.barIndex(of: entry) { parts[index].append(amount) }
        }
        self.timeline = timeline
        bars = parts.map { part in
            guard !part.isEmpty else { return nil }
            let numbers = JSONColumnSummary.Numbers(part)
            return Bar(count: numbers.count, median: numbers.median, maximum: numbers.maximum)
        }
    }
}

extension LogFieldTrend.Bar {
    public var text: String {
        localized("median \(JSONColumnSummary.Numbers.shown(median)), max \(JSONColumnSummary.Numbers.shown(maximum))")
    }
}
