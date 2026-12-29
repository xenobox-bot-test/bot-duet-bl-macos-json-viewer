import Foundation

public enum LogPlace: Equatable, Sendable {
    case line(Int)
    case clock(microseconds: Int64)
    case time(LogTimeRange)

    private static let longestLineNumber = 9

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
        var latest: Int64?
        var beginning: Int?
        for (row, entry) in entries.enumerated() {
            guard let time = entry.time?.timeOfDay else { continue }
            guard let last = latest else {
                if time == clock { return row }
                if time > clock { beginning = row }
                latest = time
                continue
            }
            if last - time > LogTime.day / 2 {
                if clock <= time || last < clock { return row }
                latest = time
            } else if time > last {
                if last < clock, clock <= time { return row }
                latest = time
            }
        }
        return beginning
    }
}
