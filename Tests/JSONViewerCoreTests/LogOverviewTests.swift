import XCTest
@testable import JSONViewerCore

final class LogOverviewTests: XCTestCase {
    private func entries(_ lines: [String]) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(lines.joined(separator: "\n")))
    }

    func testShowsWhereErrorsAndMarksAre() {
        let lines = ["INFO a", "WARN b", "ERROR c", "\tat Api.run", "INFO d", "FATAL e"].map { "2026-12-24 20:00:01 \($0)" }
        let overview = LogOverview(entries: entries(lines), marks: [5])
        XCTAssertEqual(overview.places.map(\.row), [1, 2, 4, 5])
        XCTAssertEqual(overview.places.map(\.kind), [.warning, .error, .marked, .fatal])
        XCTAssertEqual(overview.places.map(\.part), [50, 100, 200, 250])
        XCTAssertEqual(overview.row(at: 0.34), 2)
        XCTAssertEqual(overview.row(at: 0.6), 3)
        XCTAssertEqual(overview.row(at: -1), 0)
        XCTAssertEqual(overview.row(at: 2), 5)
        XCTAssertNil(LogOverview(entries: []).row(at: 0.5))
    }

    func testKeepsTheWorstLineOfEachPart() {
        let lines = (0..<3_000).map { "2026-12-24 20:00:01 \($0 % 10 == 3 ? "ERROR" : "WARN") line \($0)" }
        let overview = LogOverview(entries: entries(lines))
        XCTAssertEqual(overview.places.count, LogOverview.partCount)
        XCTAssertTrue(overview.places.allSatisfy { $0.kind == .error && $0.row == $0.part * 10 + 3 })
    }
}
