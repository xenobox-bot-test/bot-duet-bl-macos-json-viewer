public struct LogTime: Hashable, Sendable {
    enum Detail: Int8, Sendable {
        case clock
        case yearless
        case full
    }

    static let second: Int64 = 1_000_000
    static let minute = 60 * second
    static let day = 1_440 * minute
    static let yearlessYear: Int64 = 2_000

    let microseconds: Int64
    let offsetMinutes: Int16?
    let detail: Detail

    init(microseconds: Int64, offsetMinutes: Int16?, detail: Detail) {
        self.microseconds = microseconds
        self.offsetMinutes = offsetMinutes
        self.detail = detail
    }

    public init?(_ text: String) {
        guard let reading = LogTimeParser.read(text) else { return nil }
        self = reading.time
    }

    public static func text(in text: String) -> String? {
        LogTimeParser.read(text).map { String(decoding: text.utf8.prefix($0.end), as: UTF8.self) }
    }

    var timeOfDay: Int64 {
        let remainder = microseconds % LogTime.day
        return remainder < 0 ? remainder + LogTime.day : remainder
    }

    var year: Int64 {
        CivilDate(days: dayNumber).year
    }

    private var dayNumber: Int64 {
        (microseconds - timeOfDay) / LogTime.day
    }

    func inYear(_ year: Int64, detail: Detail) -> LogTime {
        let date = CivilDate(days: dayNumber)
        let days = CivilDate(year: year, month: date.month, day: date.day).days
        return LogTime(microseconds: days * LogTime.day + timeOfDay, offsetMinutes: offsetMinutes, detail: detail)
    }

    func withoutYear() -> LogTime {
        inYear(LogTime.yearlessYear, detail: .yearless)
    }

    func moved(byDays days: Int64) -> LogTime {
        let moved = LogTime(
            microseconds: microseconds + days * LogTime.day,
            offsetMinutes: offsetMinutes,
            detail: detail
        )
        return detail == .yearless ? moved.withoutYear() : moved
    }

    func completed(from other: LogTime) -> LogTime {
        switch detail {
        case .clock:
            return LogTime(
                microseconds: other.microseconds - other.timeOfDay + timeOfDay,
                offsetMinutes: other.offsetMinutes,
                detail: other.detail
            )
        case .yearless:
            return inYear(other.year, detail: other.detail)
        case .full:
            return self
        }
    }

    func distance(from other: LogTime) -> Int64 {
        guard let offsetMinutes, let otherOffset = other.offsetMinutes else {
            return microseconds - other.microseconds
        }
        return microseconds - other.microseconds - Int64(offsetMinutes - otherOffset) * LogTime.minute
    }
}

struct CivilDate {
    let year: Int64
    let month: Int64
    let day: Int64

    init(year: Int64, month: Int64, day: Int64) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(days: Int64) {
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthFromMarch = (5 * dayOfYear + 2) / 153
        day = dayOfYear - (153 * monthFromMarch + 2) / 5 + 1
        month = monthFromMarch < 10 ? monthFromMarch + 3 : monthFromMarch - 9
        year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
    }

    var days: Int64 {
        let shifted = month <= 2 ? year - 1 : year
        let era = (shifted >= 0 ? shifted : shifted - 399) / 400
        let yearOfEra = shifted - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    var isValid: Bool {
        guard (1...12).contains(month), (1...31).contains(day) else { return false }
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return day <= (isLeap ? 29 : 28)
        case 4, 6, 9, 11:
            return day <= 30
        default:
            return true
        }
    }
}
