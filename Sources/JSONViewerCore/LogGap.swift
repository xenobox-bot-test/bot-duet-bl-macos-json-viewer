import Foundation

public struct LogGap: Hashable, Sendable, CustomStringConvertible {
    let microseconds: Int64

    public init?(from previous: LogEntry, to entry: LogEntry) {
        guard entry.timestamp != nil, let time = entry.time, let previousTime = previous.time else { return nil }
        let end = time.completed(from: previousTime)
        let gap = end.distance(from: previousTime.completed(from: end))
        let passesMidnight = time.detail == .clock && previousTime.detail == .clock && gap < -LogTime.day / 2
        microseconds = passesMidnight ? gap + LogTime.day : gap
    }

    init(microseconds: Int64) {
        self.microseconds = microseconds
    }

    public var seconds: Double {
        Double(microseconds) / Double(LogTime.second)
    }

    public var description: String {
        let sign = microseconds < 0 ? "−" : "+"
        let size = microseconds.magnitude
        switch size {
        case 0:
            return "0"
        case ..<1_000:
            return "\(sign)\(size) µs"
        case ..<999_500:
            return "\(sign)\((size + 500) / 1_000) ms"
        case ..<59_995_000:
            return sign + String(format: "%.2f s", Double(size) / 1_000_000)
        default:
            let total = (size + 500_000) / 1_000_000
            let (days, hours, minutes, seconds) = (total / 86_400, total / 3_600 % 24, total / 60 % 60, total % 60)
            if days > 0 { return "\(sign)\(days) d \(hours) h" }
            return hours > 0 ? "\(sign)\(hours) h \(minutes) m" : "\(sign)\(minutes) m \(seconds) s"
        }
    }
}
