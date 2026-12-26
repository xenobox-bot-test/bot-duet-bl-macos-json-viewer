import XCTest
@testable import JSONViewerCore

final class LogFieldTrendTests: XCTestCase {
    private func entries(_ lines: [String]) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(lines.joined(separator: "\n")))
    }

    func testSumsUpEachTime() throws {
        let log = entries([
            #"{"time":"2026-12-26T20:00:01Z","ms":10}"#, #"{"time":"2026-12-26T20:00:01Z","ms":30}"#,
            #"{"time":"2026-12-26T20:00:01Z","ms":500}"#, #"{"time":"2026-12-26T20:00:02Z","ms":"slow"}"#,
            #"{"time":"2026-12-26T20:00:03Z","ms":1.5}"#, #"{"time":"2026-12-26T20:00:09Z"}"#,
        ])
        let trend = try XCTUnwrap(LogFieldTrend(of: LogField(path: ["ms"]), in: log))
        let expected: [LogFieldTrend.Bar?] = [
            LogFieldTrend.Bar(count: 3, median: 30, maximum: 500), nil,
            LogFieldTrend.Bar(count: 1, median: 1.5, maximum: 1.5),
        ]
        XCTAssertEqual(trend.bars, expected)
        XCTAssertEqual(trend.bars[0]?.text, "median 30, max 500")
        XCTAssertEqual(trend.timeline.times(of: 2...2).start, "2026-12-26 20:00:03Z")
    }

    func testNeedsTimesAndNumbers() {
        let field = LogField(path: ["ms"])
        XCTAssertNil(LogFieldTrend(of: field, in: entries([#"{"ms":1}"#, #"{"ms":2}"#])))
        XCTAssertNil(LogFieldTrend(of: field, in: entries([#"{"time":"20:00:01","ms":1}"#])))
        XCTAssertNil(LogFieldTrend(of: field, in: entries([#"{"time":"20:00:01"}"#, #"{"time":"20:00:09"}"#])))
    }

    func testKeepsEveryValueOfLongLogs() throws {
        let lines = (0..<1_000).map { "{\"ts\":\(1_798_110_000 + $0 * 60),\"ms\":\($0)}" }
        let trend = try XCTUnwrap(LogFieldTrend(of: LogField(path: ["ms"]), in: entries(lines)))
        XCTAssertLessThanOrEqual(trend.bars.count, LogTimeline.largestBarCount)
        XCTAssertEqual(trend.bars.reduce(0) { $0 + ($1?.count ?? 0) }, 1_000)
        XCTAssertEqual(trend.bars.compactMap { $0?.maximum }.max(), 999)
    }
}
