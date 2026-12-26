import Foundation

extension LogTime {
    public var hasTimeZone: Bool {
        detail == .full && offsetMinutes != nil
    }

    public func text(in timeZone: TimeZone) -> String? {
        guard detail == .full, let offsetMinutes else { return nil }
        let instant = microseconds - Int64(offsetMinutes) * LogTime.minute
        let date = Date(timeIntervalSince1970: Double(instant) / Double(LogTime.second))
        let local = LogTime(
            microseconds: instant + Int64(timeZone.secondsFromGMT(for: date)) * LogTime.second,
            offsetMinutes: nil,
            detail: .full
        )
        let day = CivilDate(days: (local.microseconds - local.timeOfDay) / LogTime.day)
        let seconds = local.timeOfDay / LogTime.second
        let milliseconds = local.timeOfDay % LogTime.second / 1_000
        let dateText = [LogTime.padded(day.year, to: 4), LogTime.padded(day.month), LogTime.padded(day.day)]
        let clockText = [seconds / 3_600, seconds / 60 % 60, seconds % 60].map { LogTime.padded($0) }
        let fraction = milliseconds == 0 ? "" : "." + LogTime.padded(milliseconds, to: 3)
        return dateText.joined(separator: "-") + " " + clockText.joined(separator: ":") + fraction
    }

    private static func padded(_ number: Int64, to length: Int = 2) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(length - digits.count, 0)) + digits
    }
}
