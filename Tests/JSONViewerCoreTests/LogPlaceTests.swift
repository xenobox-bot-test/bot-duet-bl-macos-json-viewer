import XCTest
@testable import JSONViewerCore

final class LogPlaceTests: XCTestCase {
    private func row(_ text: String, in lines: [String]) -> Int? {
        let entries = LogEntry.entries(from: NDJSONParser().parse(lines.joined(separator: "\n")))
        return LogPlace(text)?.row(in: entries)
    }

    func testFindsClockTimesOverNightAndInMixedLines() {
        let lines = ["23:58:00 INFO a", "23:59:10 INFO b", "23:59:05 INFO c", "00:00:20 INFO d", "08:00:00 INFO e"]
        XCTAssertEqual(row("23:59", in: lines), 1)
        XCTAssertEqual(row("23:59:30", in: lines), 3)
        XCTAssertEqual(row("00:00", in: lines), 3)
        XCTAssertEqual(row("07:00", in: lines), 4)
        XCTAssertEqual(row("23:50", in: lines), 0)
        XCTAssertNil(row("08:30", in: Array(lines.suffix(2))))
        XCTAssertNil(row("10:00", in: ["no time"]))
    }

    func testFindsClockTimesAcrossDays() {
        let nights = ["2026-12-24 20:00:05 INFO a", "2026-12-25 09:30:00 INFO b", "2026-12-25 09:29:00 INFO c", "2026-12-27 09:31:00 INFO d"]
        XCTAssertEqual(row("09:00", in: nights), 1)
        XCTAssertEqual(row("23:00", in: nights), 1)
        XCTAssertEqual(row("15:00", in: nights), 3)
        XCTAssertEqual(row("20:00:05", in: nights), 0)
        XCTAssertEqual(row("20:00", in: nights), 0)
        XCTAssertEqual(row("18:00", in: nights), 3)
        let clocks = ["20:00:05 INFO a", "19:59:50 INFO b", "09:30:00 INFO c"]
        XCTAssertEqual(row("23:00", in: clocks), 2)
        XCTAssertEqual(row("20:00", in: clocks), 0)
    }

    func testReadsLinesAndTimes() {
        XCTAssertEqual(LogPlace("1,520"), .line(1_520))
        XCTAssertNil(LogPlace("0"))
        XCTAssertNil(LogPlace("10:75"))
        XCTAssertNil(LogPlace("soon"))
        guard case .time? = LogPlace("2026-12-24 10:05") else { return XCTFail("A date is a time") }
    }
}
