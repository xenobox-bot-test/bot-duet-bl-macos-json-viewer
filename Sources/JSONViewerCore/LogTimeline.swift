public struct LogTimeline: Hashable, Sendable {
    public struct Bar: Hashable, Sendable {
        public private(set) var lines = 0
        public private(set) var warnings = 0
        public private(set) var errors = 0

        mutating func count(_ level: LogLevel?, by amount: Int) {
            lines += amount
            switch level {
            case .error, .fatal:
                errors += amount
            case .warning:
                warnings += amount
            case .trace, .debug, .info, nil:
                break
            }
        }

        static func + (left: Bar, right: Bar) -> Bar {
            var sum = left
            sum.lines += right.lines
            sum.warnings += right.warnings
            sum.errors += right.errors
            return sum
        }
    }

    public static let largestBarCount = 80
    private static let steps = [
        1, 5, 15, 30, 60, 300, 900, 1_800, 3_600, 10_800, 21_600, 43_200, 86_400
    ].map { Int64($0) * LogTime.second }

    public private(set) var bars: [Bar]
    private(set) var step = LogTime.second
    private var firstSlot: Int64
    private let reference: LogTime

    public init?(entries: [LogEntry]) {
        let first = entries.lazy.filter { !$0.isContinuation }.compactMap(\.time).first
        guard let first else { return nil }
        reference = first
        firstSlot = LogTimeline.slot(of: first.microseconds, step: step)
        bars = [Bar()]
        count(entries, by: 1)
    }

    public mutating func replace(_ removed: [LogEntry], with added: [LogEntry]) {
        count(removed, by: -1)
        count(added, by: 1)
    }

    public func total(of range: ClosedRange<Int>) -> Bar {
        bars[range].reduce(Bar(), +)
    }

    func barIndex(of entry: LogEntry) -> Int? {
        guard !entry.isContinuation, let time = entry.time, time.detail == reference.detail else { return nil }
        let slot = LogTimeline.slot(of: reference.microseconds + time.distance(from: reference), step: step)
        let index = Int(slot - firstSlot)
        return bars.indices.contains(index) ? index : nil
    }

    public func times(of range: ClosedRange<Int>) -> (start: String, end: String) {
        (text(at: slotStart(range.lowerBound)), text(at: slotStart(range.upperBound + 1) - LogTime.second))
    }

    private func slotStart(_ index: Int) -> Int64 {
        (firstSlot + Int64(index)) * step
    }

    private func text(at microseconds: Int64) -> String {
        LogTime(microseconds: microseconds, offsetMinutes: reference.offsetMinutes, detail: reference.detail).text
    }

    private mutating func count(_ entries: [LogEntry], by amount: Int) {
        for entry in entries where !entry.isContinuation {
            guard let time = entry.time, time.detail == reference.detail else { continue }
            let index = index(including: reference.microseconds + time.distance(from: reference))
            bars[index].count(entry.level, by: amount)
        }
    }

    private mutating func index(including microseconds: Int64) -> Int {
        while true {
            let slot = LogTimeline.slot(of: microseconds, step: step)
            let index = slot - firstSlot
            if index >= 0, index < bars.count { return Int(index) }
            let first = min(firstSlot, slot)
            let last = max(firstSlot + Int64(bars.count) - 1, slot)
            guard last - first < LogTimeline.largestBarCount else {
                widenSteps()
                continue
            }
            bars.insert(contentsOf: Array(repeating: Bar(), count: Int(firstSlot - first)), at: 0)
            bars += Array(repeating: Bar(), count: Int(last - first) + 1 - bars.count)
            firstSlot = first
            return Int(slot - first)
        }
    }

    private mutating func widenSteps() {
        let wider = LogTimeline.steps.first { $0 > step } ?? step * 2
        let first = LogTimeline.slot(of: firstSlot * step, step: wider)
        let last = LogTimeline.slot(of: (firstSlot + Int64(bars.count) - 1) * step, step: wider)
        var merged = Array(repeating: Bar(), count: Int(last - first) + 1)
        for (index, bar) in bars.enumerated() {
            let slot = LogTimeline.slot(of: slotStart(index), step: wider)
            merged[Int(slot - first)] = merged[Int(slot - first)] + bar
        }
        bars = merged
        firstSlot = first
        step = wider
    }

    private static func slot(of microseconds: Int64, step: Int64) -> Int64 {
        let quotient = microseconds / step
        return microseconds % step < 0 ? quotient - 1 : quotient
    }
}

extension LogTime {
    private static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    var text: String {
        let date = CivilDate(days: (microseconds - timeOfDay) / LogTime.day)
        let seconds = Int(timeOfDay / LogTime.second)
        let clock = [seconds / 3_600, seconds / 60 % 60, seconds % 60].map(LogTime.twoDigits).joined(separator: ":")
        switch detail {
        case .clock:
            return clock
        case .yearless:
            return "\(LogTime.monthNames[Int(date.month) - 1]) \(LogTime.twoDigits(Int(date.day))) \(clock)"
        case .full:
            let year = String(repeating: "0", count: max(0, 4 - String(date.year).count)) + String(date.year)
            let day = [Int(date.month), Int(date.day)].map(LogTime.twoDigits).joined(separator: "-")
            return "\(year)-\(day) \(clock)\(zoneText)"
        }
    }

    private var zoneText: String {
        guard let offsetMinutes else { return "" }
        guard offsetMinutes != 0 else { return "Z" }
        let minutes = Int(abs(offsetMinutes))
        return "\(offsetMinutes < 0 ? "-" : "+")\(LogTime.twoDigits(minutes / 60)):\(LogTime.twoDigits(minutes % 60))"
    }

    private static func twoDigits(_ number: Int) -> String {
        number < 10 ? "0\(number)" : String(number)
    }
}
