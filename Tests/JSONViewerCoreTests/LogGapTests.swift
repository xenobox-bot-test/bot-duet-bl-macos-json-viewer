import XCTest
@testable import JSONViewerCore

final class LogGapTests: XCTestCase {
    private func gaps(_ text: String) throws -> [String?] {
        let entries = LogEntry.entries(from: try NDJSONParser().parse(Data(text.utf8)))
        return zip(entries, entries.dropFirst()).map { LogGap(from: $0, to: $1)?.description }
    }

    func testMeasuresTimeSincePreviousLine() throws {
        XCTAssertEqual(
            try gaps("""
            2026-12-24 23:59:58,120 INFO one
            2026-12-24 23:59:58,132 INFO two
            2026-12-25 00:00:00,500 ERROR three
            java.lang.IllegalStateException: timeout
            2026-12-25 00:00:00,500 INFO four
            2026-12-25 00:00:00,250 INFO five
            """),
            ["+12 ms", "+2.37 s", nil, "0", "−250 ms"]
        )
    }

    func testPassesMidnightWithoutDates() throws {
        XCTAssertEqual(try gaps("23:59:58 INFO one\n00:00:01 INFO two\n00:03:06 INFO three"), ["+3.00 s", "+3 m 5 s"])
    }

    func testComparesTimeZonesAndSkipsLinesWithoutTime() throws {
        XCTAssertEqual(
            try gaps(#"""
            {"time":"2026-12-24T10:00:00Z","msg":"a"}
            {"time":"2026-12-24T19:00:01+09:00","msg":"b"}
            {"msg":"c"}
            {"time":"2026-12-24T11:30:01Z","msg":"d"}
            """#),
            ["+1.00 s", nil, "+1 h 30 m"]
        )
        XCTAssertEqual(try gaps("INFO one\n10:00:00 INFO two"), [nil])
    }

    func testRoundsToTheNextUnit() {
        let texts = [350, 999, 999_499, 999_500, 59_994_000, 59_999_000, 90_000_000_000].map {
            LogGap(microseconds: $0).description
        }
        XCTAssertEqual(texts, ["+350 µs", "+999 µs", "+999 ms", "+1.00 s", "+59.99 s", "+1 m 0 s", "+1 d 1 h"])
    }
}
