import XCTest
@testable import JSONViewerCore

final class LogTimeZoneTests: XCTestCase {
    private func text(_ time: String, in identifier: String) throws -> String? {
        try XCTUnwrap(LogTime(time)).text(in: try XCTUnwrap(TimeZone(identifier: identifier)))
    }

    func testMovesTimesBetweenZones() throws {
        XCTAssertEqual(try text("2026-01-01T00:30:00Z", in: "America/New_York"), "2025-12-31 19:30:00")
        XCTAssertEqual(try text("2026-07-01T00:30:00Z", in: "America/New_York"), "2026-06-30 20:30:00")
        XCTAssertEqual(try text("2026-12-26T09:00:00.007+09:00", in: "UTC"), "2026-12-26 00:00:00.007")
    }

    func testLeavesTimesWithoutZones() throws {
        for time in ["2026-12-26 09:00:00", "09:00:00"] {
            XCTAssertNil(try text(time, in: "UTC"), time)
            XCTAssertEqual(LogTime(time)?.hasTimeZone, false, time)
        }
    }
}
