import XCTest
@testable import JSONViewerCore

final class LogGroupingTests: XCTestCase {
    private func entries(_ lines: [String], firstLine: Int = 1) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(Data(lines.joined(separator: "\n").utf8), firstLine: firstLine))
    }

    func testReplacesNumbersAndIdentifiers() {
        let expected = [
            "payment 123 failed after 35ms": "payment # failed after #ms",
            "GET /v1/items/77 from 10.0.0.1:8080": "GET /v#/items/# from #",
            "order #42 total 1,200.50": "order # total #",
            "user 3fa85f64-5717-4562-b3fc-2c963f66afa6 left": "user # left",
            "request 9f8e7d6c done": "request # done",
            "token x7Kq29Zp expired": "token # expired",
            "at 0x7ffee4": "at #",
            "worker-12 idle": "worker-# idle",
            "요청 12 처리, 재시도3회": "요청 # 처리, 재시도#회",
            "no numbers here": "no numbers here",
            "facade decade": "facade decade",
            "1, 2 and 3": "#, # and #",
            "": ""
        ]
        for (message, pattern) in expected { XCTAssertEqual(LogPattern.text(of: message), pattern) }
    }

    func testCutsLongMessagesBetweenCharacters() {
        let pattern = LogPattern.text(of: String(repeating: "가", count: 1_000))
        XCTAssertEqual(pattern, String(repeating: "가", count: 133))
    }

    func testRanksGroupsByCount() {
        let grouping = LogGrouping(entries: entries([
            "20:00:01 INFO ready", "20:00:02 ERROR order 1 failed", "\tat Api.run", "20:00:03 ERROR order 22 failed",
            "20:00:04 WARN order 3 failed", "20:00:05 ERROR order 4 failed"
        ]))
        XCTAssertEqual(grouping.ranked.map(\.pattern.text), ["ERROR order # failed", "INFO ready", "WARN order # failed"])
        XCTAssertEqual(grouping.ranked.map(\.lines), [[2, 4, 6], [1], [5]])
        XCTAssertEqual(grouping.ranked.map(\.pattern.level), [.error, .info, .warning])
    }

    func testFollowsNewLinesAndReplacesTheLastOne() {
        let first = entries(["INFO job 1", "INFO job 2", "WARN ha"])
        var grouping = LogGrouping(entries: first)
        grouping.remove([first[2]])
        grouping.add(entries(["WARN half 3", "INFO job 4"], firstLine: 3))
        XCTAssertEqual(grouping.ranked.map(\.pattern.text), ["INFO job #", "WARN half #"])
        XCTAssertEqual(grouping.ranked.map(\.lines), [[1, 2, 4], [3]])
    }

    func testFilterKeepsStackTracesOfThePattern() {
        let log = entries([
            "20:00:01 ERROR order 1 failed", "\tat Api.run", "20:00:02 ERROR login 7 failed", "\tat Login.run",
            "20:00:03 ERROR order 2 failed", "20:00:04 WARN order 3 failed"
        ])
        let filter = LogFilter(pattern: LogPattern(of: log[0]))
        XCTAssertFalse(filter.isEmpty)
        XCTAssertEqual(filter.apply(to: log).map(\.id), [1, 2, 5])
        XCTAssertTrue(filter.matches(log[4]))
        XCTAssertFalse(filter.matches(log[5]))
    }

    func testFilterHidesPatternsWithTheirStackTraces() {
        let log = entries([
            "20:00:01 ERROR order 1 failed", "\tat Api.run", "20:00:02 ERROR login 7 failed", "\tat Login.run",
            "20:00:03 ERROR order 2 failed", "20:00:04 WARN order 3 failed", "20:00:05 INFO ready"
        ])
        let order = LogPattern(of: log[0])
        var filter = LogFilter(hiddenPatterns: [order])
        XCTAssertFalse(filter.isEmpty)
        XCTAssertEqual(filter.apply(to: log).map(\.id), [3, 4, 6, 7])
        XCTAssertFalse(filter.matches(log[4]))
        XCTAssertEqual(filter.apply(to: Array(log[1...]), after: log[0]).map(\.id), [3, 4, 6, 7])
        XCTAssertEqual(filter.apply(to: Array(log[3...]), after: log[2]).map(\.id), [4, 6, 7])
        filter.hiddenPatterns.insert(LogPattern(of: log[5]))
        filter.levels = [.error, .warning]
        XCTAssertEqual(filter.apply(to: log).map(\.id), [3, 4])
        XCTAssertEqual(LogFilter(pattern: order).apply(to: [log[1]], after: log[0]).map(\.id), [2])
    }
}
