import XCTest
@testable import JSONViewerUI

@MainActor
final class LogModelTests: XCTestCase {
    private func makeLog() throws -> LogModel {
        try XCTUnwrap(DocumentModel(text: """
        {"level":"info","msg":"start"}
        {"level":"error","msg":"Timeout","status":504}
        {"level":"error","msg":"refused","status":401}
        """).log)
    }

    func testCombinesFilters() async throws {
        let log = try makeLog()
        XCTAssertEqual(log.levelCounts, [.info: 1, .error: 2])
        log.toggle(.error)
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
        log.conditionText = "@.status >= 500"
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2])
        log.conditionText = ""
        log.toggle(.error)
        log.keyword = "RE"
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [3])
    }

    func testKeepsResultsWhileConditionIsInvalid() async throws {
        let log = try makeLog()
        log.conditionText = "@.status >"
        await log.waitForFilter()
        XCTAssertEqual(log.conditionError?.position, 10)
        XCTAssertEqual(log.visibleEntries.count, 3)
        log.conditionText = "$.status"
        await log.waitForFilter()
        XCTAssertNil(log.conditionError)
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
    }

    func testClearsSelectionWhenFilteredOut() async throws {
        let log = try makeLog()
        log.selection = 1
        XCTAssertNotNil(log.tree)
        log.keyword = "refused"
        await log.waitForFilter()
        XCTAssertNil(log.selection)
        XCTAssertNil(log.tree)
    }
}
