import Foundation

public struct LogTimeRange: Hashable, Sendable {
    public enum Side: Hashable, Sendable {
        case start
        case end
    }

    public struct Failure: Error, Hashable, Sendable {
        public let side: Side
        public let message: String
    }

    private struct Bound: Hashable, Sendable {
        var time: LogTime
        let span: Int64

        init?(_ text: String, side: Side) throws {
            guard !text.allSatisfy(\.isWhitespace) else { return nil }
            guard let reading = LogTimeParser.read(text), reading.isComplete else {
                throw Failure(side: side, message: localized("Enter a time such as 10:05 or 2026-12-24 10:05"))
            }
            time = reading.time
            span = reading.span
        }
    }

    private var start: Bound?
    private var end: Bound?
    private let detail: LogTime.Detail
    private var years: [Int64] = []

    public init?(from startText: String, to endText: String) throws {
        let start = try Bound(startText, side: .start)
        let end = try Bound(endText, side: .end)
        guard let detail = [start, end].compactMap({ $0?.time.detail }).max(by: { $0.rawValue < $1.rawValue }) else {
            return nil
        }
        self.start = start
        self.end = end
        self.detail = detail
        try align()
        if detail == .full {
            years = [self.start, self.end].compactMap { $0?.time.year }
        }
    }

    public func contains(_ time: LogTime) -> Bool {
        switch (detail, time.detail) {
        case (.clock, _):
            return containsRepeating(time.timeOfDay)
        case (.yearless, .clock), (.full, .clock):
            return false
        case (.yearless, .yearless):
            return containsRepeating(time.microseconds)
        case (.yearless, .full):
            return containsRepeating(time.withoutYear().microseconds)
        case (.full, .yearless):
            return years.contains { containsOnce(time.inYear($0, detail: .full)) }
        case (.full, .full):
            return containsOnce(time)
        }
    }

    private mutating func align() throws {
        guard let first = start?.time, let last = end?.time, let span = end?.span else { return }
        if first.detail.rawValue < last.detail.rawValue {
            var completed = first.completed(from: last)
            if completed.distance(from: last) >= span {
                completed = first.detail == .clock
                    ? completed.moved(byDays: -1)
                    : completed.inYear(completed.year - 1, detail: completed.detail)
            }
            start?.time = completed
        } else if last.detail.rawValue < first.detail.rawValue {
            var completed = last.completed(from: first)
            if first.distance(from: completed) >= span {
                completed = last.detail == .clock
                    ? completed.moved(byDays: 1)
                    : completed.inYear(completed.year + 1, detail: completed.detail)
            }
            end?.time = completed
        } else if detail == .full, first.distance(from: last) >= span {
            throw Failure(side: .end, message: localized("The end is before the start"))
        }
    }

    private func containsOnce(_ time: LogTime) -> Bool {
        if let start, time.distance(from: start.time) < 0 { return false }
        if let end, time.distance(from: end.time) >= end.span { return false }
        return true
    }

    private func containsRepeating(_ value: Int64) -> Bool {
        let lower = start?.time.microseconds ?? .min
        let upper = end.map { $0.time.microseconds + $0.span } ?? .max
        if start != nil, end != nil, upper <= lower { return value >= lower || value < upper }
        return value >= lower && value < upper
    }
}
