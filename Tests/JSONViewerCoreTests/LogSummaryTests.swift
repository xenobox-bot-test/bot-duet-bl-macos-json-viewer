import XCTest
@testable import JSONViewerCore

final class LogSummaryTests: XCTestCase {
    private func summary(_ text: String) -> LogSummary {
        LogSummary(of: LogEntry.entries(from: NDJSONParser().parse(text)), named: "app.log")
    }

    func testListsTheMostFrequentErrors() {
        let result = summary("""
        starting
        20:00:01 INFO ready
        20:00:02 ERROR order 7 `failed`
        \tat com.example.Orders
        20:00:03 WARN slow
        20:00:04 ERROR no space left
        20:00:05 ERROR order 9 `failed`
        """)
        XCTAssertEqual(result.markdown, """
        **app.log**

        - 7 lines
        - 20:00:01 to 20:00:05
        - ERROR 3, WARNING 1, INFO 1

        Most frequent ERROR lines:

        - 2× `\(result.kinds[0].example)` (line 3)
        - 1× `\(result.kinds[1].example)` (line 6)

        """)
        XCTAssertTrue(result.kinds[0].example.hasSuffix("order 7 'failed'"))
        XCTAssertTrue(result.kinds[1].example.hasSuffix("no space left"))
    }

    func testFallsBackToOtherLines() {
        XCTAssertEqual(summary("20:00:01 WARN slow\n20:00:02 INFO a").shownLevel, .warning)
        let plain = summary((0..<7).map { "\(["one", "two", "three", "four", "five", "six", "seven"][$0]) ready" }.joined(separator: "\n"))
        XCTAssertNil(plain.shownLevel)
        XCTAssertNil(plain.start)
        XCTAssertEqual(plain.kinds.count, 5)
        XCTAssertTrue(plain.markdown.contains("Most frequent lines:\n"))
        XCTAssertTrue(plain.markdown.hasSuffix("- and 2 other kinds\n"))
        XCTAssertEqual(LogSummary(of: [], named: "a").markdown, "**a**\n\n- 0 lines\n")
        let long = summary("ERROR " + String(repeating: "x", count: 400))
        XCTAssertEqual(long.kinds.first?.example.count, 161)
    }
}
