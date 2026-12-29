import Foundation

public enum LogPlace: Equatable, Sendable {
    case line(Int)
    case clock(microseconds: Int64)
    case time(LogTimeRange)

    private static let longestLineNumber = 9
    private static let longestDisorder = 60 * LogTime.minute
    private static let shortestWait = 60 * LogTime.minute

    public init?(_ text: String) {
        let digits = text.filter { !$0.isWhitespace && $0 != "," }
        if digits.count <= LogPlace.longestLineNumber, let line = Int(digits) {
            guard line > 0 else { return nil }
            self = .line(line)
        } else if let reading = LogTimeParser.read(text), reading.isComplete, reading.time.detail == .clock {
            self = .clock(microseconds: reading.time.microseconds)
        } else if let range = try? LogTimeRange(from: text, to: "") {
            self = .time(range)
        } else {
            return nil
        }
    }

    public func row(in entries: [LogEntry]) -> Int? {
        switch self {
        case .line(let line):
            return entries.firstIndex { $0.id >= line } ?? entries.indices.last
        case .clock(let clock):
            return LogPlace.row(passing: clock, in: entries)
        case .time(let range):
            return entries.firstIndex { entry in entry.time.map(range.contains) ?? false }
        }
    }

    private static func row(passing clock: Int64, in entries: [LogEntry]) -> Int? {
        var latest: LogTime?
        var beginning: Int?
        for (row, entry) in entries.enumerated() {
            guard let time = entry.time else { continue }
            guard let last = latest else {
                let wait = time.timeOfDay - clock
                if (0...shortestWait).contains(wait) { return row }
                if wait > 0 { beginning = row }
                latest = time
                continue
            }
            let elapsed = elapsed(from: last, to: time)
            guard elapsed > 0 else { continue }
            let distance = (clock - last.timeOfDay + LogTime.day - 1) % LogTime.day + 1
            if distance <= elapsed { return row }
            latest = time
        }
        return beginning
    }

    private static func elapsed(from last: LogTime, to time: LogTime) -> Int64 {
        guard last.detail == .clock || time.detail == .clock else { return time.microseconds - last.microseconds }
        let difference = time.timeOfDay - last.timeOfDay
        return difference < -longestDisorder ? difference + LogTime.day : difference
    }
}
