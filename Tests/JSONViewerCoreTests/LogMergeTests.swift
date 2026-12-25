import XCTest
@testable import JSONViewerCore

final class LogMergeTests: XCTestCase {
    private func entries(_ lines: [String]) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(lines.joined(separator: "\n")))
    }

    private func merged(_ first: [String], _ second: [String]) throws -> [LogEntry] {
        try LogMerge(entries(first), with: entries(second), source: 1).entries
    }

    private func failure(_ first: [String], _ second: [String]) -> LogMergeError? {
        do {
            _ = try merged(first, second)
            return nil
        } catch {
            return error as? LogMergeError
        }
    }

    func testPutsLinesInOrderOfTime() throws {
        let merged = try merged(
            ["20:00:01 INFO a1", "20:00:03 INFO a2", "20:00:03 INFO a3"],
            ["20:00:00 INFO b1", "20:00:03 INFO b2", "20:00:04 INFO b3"]
        )
        XCTAssertEqual(merged.map { String($0.message.suffix(2)) }, ["b1", "a1", "a2", "a3", "b2", "b3"])
        XCTAssertEqual(merged.map(\.source), [1, 0, 0, 0, 1, 1])
        XCTAssertEqual(merged.map(\.id), Array(1...6))
    }

    func testKeepsStackTracesTogether() throws {
        let merged = try merged(
            ["loading", "20:00:01 ERROR a1", "\tat Api.run", "Caused by: timeout", "20:00:05 INFO a2"],
            ["20:00:01 INFO b1", "20:00:01 ERROR b2", "\tat Job.run", "20:00:02 INFO b3"]
        )
        XCTAssertEqual(merged.map(\.record.rawText), [
            "loading", "20:00:01 ERROR a1", "\tat Api.run", "Caused by: timeout",
            "20:00:01 INFO b1", "20:00:01 ERROR b2", "\tat Job.run", "20:00:02 INFO b3", "20:00:05 INFO a2"
        ])
        XCTAssertEqual(merged[6].level, .error)
        XCTAssertTrue(merged[6].isContinuation)
    }

    func testComparesTimeZones() throws {
        let merged = try merged(
            ["{\"time\":\"2026-12-24T20:00:01+09:00\",\"msg\":\"seoul\"}", "{\"time\":\"2026-12-24T20:00:03+09:00\",\"msg\":\"seoul\"}"],
            ["{\"time\":\"2026-12-24T11:00:02Z\",\"msg\":\"london\"}"]
        )
        XCTAssertEqual(merged.map(\.message), ["seoul", "london", "seoul"])
    }

    func testCrossesMidnightWithoutDates() throws {
        let merged = try merged(
            ["23:59:58 INFO a1", "00:00:01 INFO a2", "00:00:05 INFO a3"],
            ["23:59:57 INFO b1", "23:59:59 INFO b2", "00:00:03 INFO b3"]
        )
        XCTAssertEqual(merged.map { String($0.message.suffix(2)) }, ["b1", "a1", "b2", "a2", "b3", "a3"])
    }

    func testExplainsLogsThatCannotBeOrdered() {
        XCTAssertEqual(failure(["INFO a"], ["20:00:00 INFO b"]), .noTimes)
        XCTAssertEqual(failure(["20:00:00 INFO a"], []), .noTimes)
        XCTAssertEqual(failure(["20:00:00 INFO a"], ["2026-12-24 20:00:00 INFO b"]), .differentTimes)
    }
}
