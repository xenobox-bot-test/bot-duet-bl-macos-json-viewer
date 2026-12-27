import XCTest
@testable import JSONViewerCore

final class LogFilterTests: XCTestCase {
    private func entries(_ text: String) -> [LogEntry] {
        NDJSONParser().parse(text).map(LogEntry.init(record:))
    }

    private let sample = """
    {"ts":1,"level":"INFO","msg":"boot"}
    {"timestamp":"t2","severity":"Warning","message":"slow \\ud55c\\uae00"}
    {"level":50,"msg":"failed","http":{"status":503}}
    2026-12-24 ERROR [main] disk full
    just an Error mention
    {"level":"custom","event":"noop"}
    """

    func testExtractsFields() {
        let entries = entries(sample)
        XCTAssertEqual(entries.map(\.level), [.info, .warning, .error, .error, nil, nil])
        XCTAssertEqual(entries.map(\.timestamp), ["1", "t2", nil, nil, nil, nil])
        XCTAssertEqual(entries.map(\.message), [
            "boot", "slow 한글", "failed", "2026-12-24 ERROR [main] disk full", "just an Error mention", "noop"
        ])
    }

    func testMapsLevelNamesAndNumbers() {
        XCTAssertEqual(LogLevel(name: "WARN"), .warning)
        XCTAssertEqual(LogLevel(name: "critical"), .fatal)
        XCTAssertNil(LogLevel(name: "unknown"))
        XCTAssertEqual([10, 20, 30, 40, 50, 60].map { LogLevel(number: $0) }, [.trace, .debug, .info, .warning, .error, .fatal])
        XCTAssertNil(LogLevel(number: 3))
    }

    func testFiltersByLevelAndKeyword() {
        let entries = entries(sample)
        XCTAssertEqual(LogFilter(levels: [.error]).apply(to: entries).map(\.id), [3, 4])
        XCTAssertEqual(LogFilter(keyword: "DISK").apply(to: entries).map(\.id), [4])
        XCTAssertEqual(LogFilter(keyword: "한글").apply(to: entries).map(\.id), [2])
        XCTAssertEqual(LogFilter(keyword: "/^just|slow [가-힣]+/").apply(to: entries).map(\.id), [2, 5])
        XCTAssertEqual(LogFilter(levels: [.info], keyword: "disk").apply(to: entries), [])
        XCTAssertEqual(LogFilter().apply(to: entries), entries)
    }

    func testAddsLinesAroundMatches() {
        let entries = entries((1...5).map { "line \($0)" }.joined(separator: "\n"))
        func shown(_ matches: [Int], _ count: Int) -> [Int] {
            LogFilter.addingLines(around: matches.map { entries[$0 - 1] }, count: count, from: entries).map(\.id)
        }
        XCTAssertEqual(entries.map(\.id), [1, 2, 3, 4, 5])
        XCTAssertEqual(shown([3], 1), [2, 3, 4])
        XCTAssertEqual(shown([1, 5], 1), [1, 2, 4, 5])
        XCTAssertEqual(shown([2, 3], 1), [1, 2, 3, 4])
        XCTAssertEqual(shown([1, 3], 9), [1, 2, 3, 4, 5])
        XCTAssertEqual(shown([2, 4], 0), [2, 4])
        XCTAssertEqual(shown([], 3), [])
    }

    func testFiltersByPathAndPredicate() throws {
        let entries = entries(sample)
        func ids(_ source: String) throws -> [Int] {
            LogFilter(condition: try LogFilter.Condition(source)).apply(to: entries).map(\.id)
        }
        XCTAssertEqual(try ids("$.http.status"), [3])
        XCTAssertEqual(try ids("@.http.status >= 500"), [3])
        XCTAssertEqual(try ids("(@.level == 'INFO' || @.event == 'noop')"), [1, 6])
        XCTAssertEqual(try ids("!@.level"), [2])
        XCTAssertNil(try LogFilter.Condition("  "))
    }

    func testReportsPredicateErrors() {
        XCTAssertThrowsError(try JSONPredicate("@.a == 1 )")) { error in
            XCTAssertEqual((error as? JSONPathError)?.position, 9)
        }
    }
}
