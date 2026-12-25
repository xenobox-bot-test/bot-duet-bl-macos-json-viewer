import XCTest
@testable import JSONViewerCore

final class LogTimelineTests: XCTestCase {
    private func entries(_ lines: [String]) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(lines.joined(separator: "\n")))
    }

    private func timeline(_ lines: String...) throws -> LogTimeline {
        try XCTUnwrap(LogTimeline(entries: entries(lines)))
    }

    func testCountsLinesPerSecond() throws {
        let timeline = try timeline(
            "2026-12-24 20:00:01 INFO one", "2026-12-24 20:00:01 WARN two", "2026-12-24 20:00:04 ERROR three",
            "\tat Api.run", "2026-12-24 20:00:04 FATAL four"
        )
        XCTAssertEqual(timeline.bars.map(\.lines), [2, 0, 0, 2])
        XCTAssertEqual(timeline.bars.map(\.warnings), [1, 0, 0, 0])
        XCTAssertEqual(timeline.bars.map(\.errors), [0, 0, 0, 2])
        XCTAssertEqual(timeline.total(of: 0...3).lines, 4)
        let times = timeline.times(of: 1...3)
        XCTAssertEqual(times.start, "2026-12-24 20:00:02")
        XCTAssertEqual(times.end, "2026-12-24 20:00:04")
    }

    func testWidensStepsForLongLogs() throws {
        let lines = (0..<1_000).map { index in
            "2026-12-24 \(index / 60 < 10 ? "0" : "")\(index / 60):\(index % 60 < 10 ? "0" : "")\(index % 60):30 INFO \(index)"
        }
        let timeline = try XCTUnwrap(LogTimeline(entries: entries(lines)))
        XCTAssertEqual(timeline.step, 900 * LogTime.second)
        XCTAssertEqual(timeline.bars.count, 67)
        XCTAssertEqual(timeline.bars.prefix(66).map(\.lines), Array(repeating: 15, count: 66))
        XCTAssertEqual(timeline.bars.last?.lines, 10)
        XCTAssertEqual(LogTimeline(entries: entries(lines.reversed()))?.bars, timeline.bars)
        XCTAssertEqual(timeline.times(of: 1...1).start, "2026-12-24 00:15:00")
        XCTAssertEqual(timeline.times(of: 1...1).end, "2026-12-24 00:29:59")
    }

    func testBarTimesSelectTheSameLines() throws {
        let logs = [
            ["2026-12-31 23:59:58 INFO a", "2026-12-31 23:59:59 INFO b", "2027-01-01 00:00:00 INFO c", "2027-01-01 00:02:30 INFO d"],
            ["23:59:57 INFO a", "23:59:59 INFO b", "00:00:01 INFO c", "10:05:00 INFO d"],
            ["Dec 24 20:00:01 host app: ERROR a", "Dec 24 20:00:03 host app: INFO b", "Dec 25 01:00:00 host app: INFO c"],
            ["{\"time\":\"2026-12-24T20:00:01+09:00\",\"level\":\"info\"}", "{\"time\":\"2026-12-24T11:03:01Z\",\"level\":\"info\"}"],
            ["{\"ts\":1798110001,\"level\":\"info\"}", "{\"ts\":1798113601.5,\"level\":\"error\"}"]
        ]
        for lines in logs {
            let entries = entries(lines)
            let timeline = try XCTUnwrap(LogTimeline(entries: entries), lines[0])
            XCTAssertEqual(timeline.bars.map(\.lines).reduce(0, +), lines.count, lines[0])
            for (index, bar) in timeline.bars.enumerated() where bar.lines > 0 {
                let times = timeline.times(of: index...index)
                let range = try XCTUnwrap(LogTimeRange(from: times.start, to: times.end))
                let matching = entries.filter { $0.time.map(range.contains) ?? false }
                XCTAssertEqual(matching.count, bar.lines, "\(times)")
            }
        }
    }

    func testFollowsNewLinesAndReplacesTheLastOne() throws {
        let first = entries(["20:00:01 INFO one", "20:00:02 WARN half"])
        var timeline = try XCTUnwrap(LogTimeline(entries: first))
        let added = entries(["20:00:02 ERROR whole", "20:00:03 INFO three", "20:05:00 INFO four"])
        timeline.replace([first[1]], with: added)
        XCTAssertEqual(timeline, LogTimeline(entries: [first[0]] + added))
        XCTAssertEqual(timeline.bars.map(\.warnings).reduce(0, +), 0)
        XCTAssertEqual(timeline.bars.map(\.errors).reduce(0, +), 1)
        XCTAssertEqual(timeline.bars.first?.lines, 3)
    }

    func testSurvivesDistantTimes() throws {
        let timeline = try timeline("1970-01-01 00:00:00 INFO reset clock", "2026-12-24 20:00:00 INFO one", "0001-01-01 00:00:00 INFO zero")
        XCTAssertLessThanOrEqual(timeline.bars.count, LogTimeline.largestBarCount)
        XCTAssertEqual(timeline.bars.map(\.lines).reduce(0, +), 3)
    }

    func testNeedsTimes() {
        XCTAssertNil(LogTimeline(entries: []))
        XCTAssertNil(LogTimeline(entries: entries(["INFO one", "ERROR two"])))
    }
}
