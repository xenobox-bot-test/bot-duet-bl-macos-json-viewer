struct LogTimeParser {
    struct Reading {
        let time: LogTime
        let span: Int64
        let end: Int
        let isComplete: Bool
    }

    private struct Clock {
        var microseconds: Int64
        var span: Int64
        var offsetMinutes: Int16?
        var end: Int
    }

    private struct Digits {
        let value: UInt64
        let count: Int
        let end: Int
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

    let bytes: UnsafeBufferPointer<UInt8>

    static func read(_ text: String) -> Reading? {
        var text = text
        return text.withUTF8 { LogTimeParser(bytes: $0).read() }
    }

    func read() -> Reading? {
        let start = skipSpaces(from: 0)
        if let reading = epoch(at: start) ?? yearFirst(at: start) ?? clockOnly(at: start) { return reading }
        let date = skipWeekday(from: start)
        return monthFirst(at: date) ?? dayFirst(at: date)
    }

    private func epoch(at start: Int) -> Reading? {
        guard let whole = digits(at: start) else { return nil }
        let microseconds: UInt64
        var span: Int64 = 1
        var end = whole.end
        switch whole.count {
        case 9, 10:
            let fraction = self.fraction(at: whole.end)
            microseconds = whole.value * 1_000_000 + UInt64(fraction?.microseconds ?? 0)
            span = fraction?.span ?? LogTime.second
            end = fraction?.end ?? whole.end
        case 12, 13:
            microseconds = whole.value * 1_000
            span = 1_000
            end = fraction(at: whole.end)?.end ?? whole.end
        case 15, 16:
            microseconds = whole.value
        case 18, 19:
            microseconds = whole.value / 1_000
        default:
            return nil
        }
        guard isAtEnd(end) else { return nil }
        let time = LogTime(microseconds: Int64(microseconds), offsetMinutes: 0, detail: .full)
        return Reading(time: time, span: span, end: end, isComplete: true)
    }

    private func yearFirst(at start: Int) -> Reading? {
        guard let year = digits(at: start), year.count == 4,
              let separator = byte(at: year.end), separator == Byte.minus || separator == Byte.slash,
              let month = digits(at: year.end + 1), month.count <= 2, byte(at: month.end) == separator,
              let day = digits(at: month.end + 1), day.count <= 2 else { return nil }
        let date = CivilDate(year: Int64(year.value), month: Int64(month.value), day: Int64(day.value))
        let gap = byte(at: day.end)
        let hasTime = gap == Byte.space || gap.map { $0 & 0xDF } == Byte.upperT
        return reading(of: date, detail: .full, clock: hasTime ? self.clock(at: skipSpaces(from: day.end + 1)) : nil, end: day.end)
    }

    private func monthFirst(at start: Int) -> Reading? {
        guard let month = self.month(at: start), let day = digits(at: skipSpaces(from: start + 3)), day.count <= 2 else {
            return nil
        }
        let clock = self.clock(at: skipSpaces(from: day.end))
        let end = clock?.end ?? day.end
        if let year = digits(at: skipSpaces(from: end)), year.count == 4 {
            let date = CivilDate(year: Int64(year.value), month: month, day: Int64(day.value))
            return reading(of: date, detail: .full, clock: clock, end: year.end, endsWithDate: true)
        }
        let date = CivilDate(year: LogTime.yearlessYear, month: month, day: Int64(day.value))
        return reading(of: date, detail: .yearless, clock: clock, end: day.end)
    }

    private func dayFirst(at start: Int) -> Reading? {
        guard let day = digits(at: start), day.count <= 2,
              let separator = byte(at: day.end), [Byte.slash, Byte.minus, Byte.space].contains(separator),
              let month = self.month(at: day.end + 1), byte(at: day.end + 4) == separator,
              let year = digits(at: day.end + 5), year.count == 4 else { return nil }
        let date = CivilDate(year: Int64(year.value), month: month, day: Int64(day.value))
        let gap = byte(at: year.end)
        let hasTime = gap == Byte.colon || gap == Byte.space
        return reading(of: date, detail: .full, clock: hasTime ? self.clock(at: skipSpaces(from: year.end + 1)) : nil, end: year.end)
    }

    private func clockOnly(at start: Int) -> Reading? {
        guard let clock = self.clock(at: start, readsZoneAfterMinutes: false) else { return nil }
        let time = LogTime(microseconds: clock.microseconds, offsetMinutes: nil, detail: .clock)
        return Reading(time: time, span: clock.span, end: clock.end, isComplete: isAtEnd(clock.end))
    }

    private func reading(
        of date: CivilDate,
        detail: LogTime.Detail,
        clock: Clock?,
        end: Int,
        endsWithDate: Bool = false
    ) -> Reading? {
        guard date.isValid else { return nil }
        let time = LogTime(
            microseconds: date.days * LogTime.day + (clock?.microseconds ?? 0),
            offsetMinutes: clock?.offsetMinutes,
            detail: detail
        )
        let last = endsWithDate ? end : clock?.end ?? end
        return Reading(time: time, span: clock?.span ?? LogTime.day, end: last, isComplete: isAtEnd(last))
    }

    private func clock(at start: Int, readsZoneAfterMinutes: Bool = true) -> Clock? {
        guard let hour = digits(at: start), hour.count <= 2, hour.value < 24, byte(at: hour.end) == Byte.colon,
              let minute = digits(at: hour.end + 1), minute.count == 2, minute.value < 60 else { return nil }
        var clock = Clock(
            microseconds: Int64(hour.value * 60 + minute.value) * LogTime.minute,
            span: LogTime.minute,
            offsetMinutes: nil,
            end: minute.end
        )
        var hasSeconds = false
        if byte(at: minute.end) == Byte.colon, let second = digits(at: minute.end + 1),
           second.count == 2, second.value <= 60 {
            hasSeconds = true
            clock.microseconds += Int64(min(second.value, 59)) * LogTime.second
            clock.span = LogTime.second
            clock.end = second.end
            if let fraction = self.fraction(at: second.end) {
                clock.microseconds += fraction.microseconds
                clock.span = fraction.span
                clock.end = fraction.end
            }
        }
        if hasSeconds || readsZoneAfterMinutes, let zone = self.zone(at: clock.end) {
            clock.offsetMinutes = zone.minutes
            clock.end = zone.end
        }
        return clock
    }

    private func fraction(at start: Int) -> (microseconds: Int64, span: Int64, end: Int)? {
        guard byte(at: start) == Byte.period || byte(at: start) == Byte.comma else { return nil }
        var microseconds: Int64 = 0
        var span = LogTime.second
        var index = start + 1
        while let digit = self.digit(at: index) {
            if span > 1 {
                span /= 10
                microseconds += Int64(digit) * span
            }
            index += 1
        }
        return index > start + 1 ? (microseconds, span, index) : nil
    }

    private func zone(at start: Int) -> (minutes: Int16, end: Int)? {
        let sign = byte(at: start) == Byte.space ? start + 1 : start
        guard let first = byte(at: sign) else { return nil }
        if first == Byte.plus || first == Byte.minus {
            guard let offset = self.offset(at: sign + 1) else { return nil }
            return (first == Byte.minus ? -offset.minutes : offset.minutes, offset.end)
        }
        let end = endOfLetters(from: sign)
        switch end - sign {
        case 1 where first & 0xDF == Byte.upperZ && sign == start:
            return (0, end)
        case 3 where ["utc", "gmt"].contains(lowercased(sign..<end)):
            return (0, end)
        default:
            return nil
        }
    }

    private func offset(at start: Int) -> (minutes: Int16, end: Int)? {
        guard let first = digits(at: start) else { return nil }
        var hours = first.value
        var minutes: UInt64 = 0
        var end = first.end
        if first.count == 4 {
            hours = first.value / 100
            minutes = first.value % 100
        } else {
            guard first.count == 2 else { return nil }
            if byte(at: first.end) == Byte.colon, let second = digits(at: first.end + 1), second.count == 2 {
                minutes = second.value
                end = second.end
            }
        }
        guard hours <= 14, minutes < 60, minutes % 15 == 0 else { return nil }
        return (Int16(hours * 60 + minutes), end)
    }

    private func skipWeekday(from start: Int) -> Int {
        let end = endOfLetters(from: start)
        guard end - start == 3, LogTimeParser.weekdays.contains(lowercased(start..<end)) else { return start }
        return skipSpaces(from: byte(at: end) == Byte.comma ? end + 1 : end)
    }

    private func month(at start: Int) -> Int64? {
        guard endOfLetters(from: start) == start + 3 else { return nil }
        return LogTimeParser.months.firstIndex(of: lowercased(start..<start + 3)).map { Int64($0 + 1) }
    }

    private func lowercased(_ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self).lowercased()
    }

    private func endOfLetters(from start: Int) -> Int {
        var end = start
        while let letter = byte(at: end), (0x41...0x5A).contains(letter & 0xDF) { end += 1 }
        return end
    }

    private func digits(at start: Int) -> Digits? {
        var value: UInt64 = 0
        var index = start
        while let digit = self.digit(at: index) {
            guard index - start < 19 else { return nil }
            value = value * 10 + UInt64(digit)
            index += 1
        }
        return index > start ? Digits(value: value, count: index - start, end: index) : nil
    }

    private func digit(at index: Int) -> UInt8? {
        guard let byte = self.byte(at: index), (Byte.zero...Byte.nine).contains(byte) else { return nil }
        return byte - Byte.zero
    }

    private func skipSpaces(from start: Int) -> Int {
        var index = start
        while byte(at: index) == Byte.space || byte(at: index) == Byte.tab { index += 1 }
        return index
    }

    private func isAtEnd(_ index: Int) -> Bool {
        skipSpaces(from: index) >= bytes.count
    }

    private func byte(at index: Int) -> UInt8? {
        bytes.indices.contains(index) ? bytes[index] : nil
    }
}
