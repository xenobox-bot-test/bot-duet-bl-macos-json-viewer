import XCTest
@testable import JSONViewerCore

final class LogTimeRangeTests: XCTestCase {
    private func contains(_ from: String, _ to: String, _ time: String) throws -> Bool {
        let range = try XCTUnwrap(LogTimeRange(from: from, to: to))
        return range.contains(try XCTUnwrap(LogTime(time), time))
    }

    private func failure(_ from: String, _ to: String) -> LogTimeRange.Failure? {
        do {
            _ = try LogTimeRange(from: from, to: to)
            return nil
        } catch {
            return error as? LogTimeRange.Failure
        }
    }

    func testReadsTheSameMomentFromEveryNotation() throws {
        let expected: Int64 = 1_798_106_712_000_000
        let notations = [
            "2026-12-24 10:05:12", "2026/12/24 10:05:12", "2026-12-24T10:05:12Z", "2026-12-24T10:05:12.000+00:00",
            "2026-12-24 10:05:12 UTC", "24/Dec/2026:10:05:12 +0000", "Thu Dec 24 10:05:12.000 2026",
            "Thu Dec 24 10:05:12 UTC 2026", "Thu, 24 Dec 2026 10:05:12 GMT", "24-Dec-2026 10:05:12",
            "1798106712", "1798106712.000", "1798106712000", "1798106712000000", "1798106712000000000"
        ]
        for notation in notations {
            let time = try XCTUnwrap(LogTime(notation), notation)
            XCTAssertEqual(time.microseconds, expected, notation)
            XCTAssertEqual(time.detail, .full, notation)
        }
        XCTAssertEqual(LogTime("2026-12-24T10:05:12,25")?.microseconds, expected + 250_000)
        XCTAssertEqual(LogTime("2026-12-24T10:05:12.123456789Z")?.microseconds, expected + 123_456)
        XCTAssertEqual(LogTime("Dec 24 10:05:12")?.detail, .yearless)
        XCTAssertEqual(LogTime("10:05:12")?.detail, .clock)
    }

    func testRejectsTextThatIsNotATime() {
        for text in ["", "t2", "1", "2026", "10", "10:5", "24:00", "10:60", "2026-02-29", "2026-13-01", "Foo 3 10:05", "20261224100512"] {
            XCTAssertNil(LogTime(text), text)
        }
        XCTAssertEqual(LogTime.text(in: "2026-12-24T10:05:12+09:00[Asia/Seoul]"), "2026-12-24T10:05:12+09:00")
    }

    func testConvertsDatesInBothDirections() {
        for days in stride(from: Int64(-800_000), through: 800_000, by: 97) {
            let date = CivilDate(days: days)
            XCTAssertTrue(date.isValid)
            XCTAssertEqual(CivilDate(year: date.year, month: date.month, day: date.day).days, days)
        }
        XCTAssertEqual(CivilDate(year: 1970, month: 1, day: 1).days, 0)
    }

    func testIncludesTheWholeUnitAtTheEnd() throws {
        XCTAssertTrue(try contains("10:05", "10:10", "2026-12-24 10:10:59.999"))
        XCTAssertFalse(try contains("10:05", "10:10", "2026-12-24 10:11:00"))
        XCTAssertFalse(try contains("10:05", "10:10", "2026-12-24 10:04:59"))
        XCTAssertTrue(try contains("", "2026-12-24", "2026-12-24 23:59:59"))
        XCTAssertFalse(try contains("", "2026-12-24", "2026-12-25 00:00:00"))
        XCTAssertTrue(try contains("", "10:10:05.12", "10:10:05.129"))
        XCTAssertFalse(try contains("", "10:10:05.12", "10:10:05.130"))
        XCTAssertTrue(try contains("2026-12-24 10:05", "", "2027-01-01 00:00:00"))
    }

    func testRepeatsClockRangeEveryDayAndCrossesMidnight() throws {
        for day in ["2026-12-23", "2026-12-24"] {
            XCTAssertTrue(try contains("23:50", "00:10", "\(day) 23:55:00"))
            XCTAssertTrue(try contains("23:50", "00:10", "\(day) 00:10:30"))
            XCTAssertFalse(try contains("23:50", "00:10", "\(day) 12:00:00"))
        }
        XCTAssertTrue(try contains("23:50", "", "1960-01-01 23:55:00"))
    }

    func testCompletesTheOtherSide() throws {
        XCTAssertTrue(try contains("2026-12-24 23:50", "00:10", "2026-12-25 00:05:00"))
        XCTAssertFalse(try contains("2026-12-24 23:50", "00:10", "2026-12-24 00:05:00"))
        XCTAssertFalse(try contains("2026-12-24 10:00", "10:10", "2026-12-25 10:05:00"))
        XCTAssertTrue(try contains("23:50", "2026-12-25 00:10", "2026-12-24 23:55:00"))
        XCTAssertFalse(try contains("23:50", "2026-12-25 00:10", "2026-12-25 23:55:00"))
        XCTAssertTrue(try contains("Dec 31 23:00", "2027-01-01 01:00", "2026-12-31 23:30:00"))
        XCTAssertFalse(try contains("Dec 31 23:00", "2027-01-01 01:00", "2027-12-31 23:30:00"))
    }

    func testComparesTimesWithoutYear() throws {
        XCTAssertTrue(try contains("2026-12-24 10:00", "2026-12-24 11:00", "Dec 24 10:30:00"))
        XCTAssertFalse(try contains("2026-12-24 10:00", "2026-12-24 11:00", "Dec 23 10:30:00"))
        XCTAssertTrue(try contains("2026-12-31", "2027-01-01", "Jan  1 10:30:00"))
        XCTAssertTrue(try contains("Dec 31", "Jan 1", "2027-01-01 10:30:00"))
        XCTAssertFalse(try contains("Dec 31", "Jan 1", "2027-01-02 10:30:00"))
        XCTAssertTrue(try contains("Dec 31 23:50", "00:10", "Jan  1 00:05:00"))
        XCTAssertFalse(try contains("2026-12-24", "", "10:30:00"))
    }

    func testUsesZonesOnlyWhenBothSidesHaveOne() throws {
        XCTAssertTrue(try contains("2026-12-24T10:05Z", "2026-12-24T10:10Z", "2026-12-24T19:07:00+09:00"))
        XCTAssertFalse(try contains("2026-12-24T10:05Z", "2026-12-24T10:10Z", "2026-12-24T10:07:00+09:00"))
        XCTAssertTrue(try contains("2026-12-24 10:05", "2026-12-24 10:10", "2026-12-24T10:07:00+09:00"))
        XCTAssertTrue(try contains("2026-12-24T19:05+09:00", "19:10", "1798106712"))
    }

    func testReportsWhichSideIsWrong() throws {
        XCTAssertEqual(failure("10:0", "10:10")?.side, .start)
        XCTAssertEqual(failure("10:05", "later")?.side, .end)
        XCTAssertEqual(failure("10:05-10:10", "")?.side, .start)
        XCTAssertEqual(failure("2026-12-24 10:10", "2026-12-24 10:05")?.message, "The end is before the start")
        XCTAssertNil(failure("2026-12-24 10:05:30", "2026-12-24 10:05"))
        XCTAssertNil(try LogTimeRange(from: " ", to: ""))
    }

    func testFiltersLinesAndKeepsUntimedLinesWithTheLineBefore() throws {
        let text = """
        starting
        2026-12-24 10:04:58,120 INFO boot
        2026-12-24 10:05:01,004 ERROR failed
        java.lang.IllegalStateException: timeout
        \tat com.example.Api.run(Api.java:41)
        {"time":"2026-12-24T10:06:00Z","level":"info","msg":"json"}
        {"level":"info","msg":"no time"}
        [2026-12-24 10:11:00] INFO done
        """
        let entries = LogEntry.entries(from: NDJSONParser().parse(text))
        let range = try LogTimeRange(from: "10:05", to: "10:10")
        XCTAssertEqual(LogFilter(timeRange: range).apply(to: entries).map(\.id), [3, 4, 5, 6, 7])
        XCTAssertEqual(LogFilter(levels: [.error], timeRange: range).apply(to: entries).map(\.id), [3, 4, 5])
        XCTAssertFalse(LogFilter(timeRange: range).isEmpty)
        XCTAssertNil(entries[0].time)
    }
}
