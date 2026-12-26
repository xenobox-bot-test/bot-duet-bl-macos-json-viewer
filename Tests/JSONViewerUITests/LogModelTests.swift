import JSONViewerCore
import XCTest
@testable import JSONViewerUI

@MainActor
final class LogModelTests: XCTestCase {
    func testNarrowsByFieldValues() async throws {
        let model = DocumentModel(text: """
        {"msg":"a","status":200,"user":"kim"}
        {"msg":"b","status":500,"user":"kim"}
        {"msg":"c","status":500,"user":"lee"}
        """)
        let log = try XCTUnwrap(model.log)
        let status = try XCTUnwrap(log.fields.first { $0.name == "status" })
        let user = try XCTUnwrap(log.fields.first { $0.name == "user" })
        let all = await log.values(of: status)
        XCTAssertEqual(all.items.map(\.count), [2, 1])
        log.addCondition(try XCTUnwrap(status.condition(all.items[0].value)))
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
        let users = await log.values(of: user)
        XCTAssertEqual(users.items.map(\.count), [1, 1])
        log.addCondition("@.user != 'kim'")
        XCTAssertEqual(log.conditionText, "@.status == 500 && @.user != 'kim'")
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [3])
        log.conditionText = "@.a || @.b"
        log.addCondition("@.c")
        XCTAssertEqual(log.conditionText, "(@.a || @.b) && @.c")
        log.conditionText = "$.a"
        log.addCondition("@.c")
        XCTAssertEqual(log.conditionText, "@.c")
    }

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

    func testShowsLinesAroundMatchesWhileTheLogGrows() async throws {
        func text(_ lines: ClosedRange<Int>) -> String {
            lines.map { "{\"msg\":\"\($0 % 7 == 0 ? "hit" : "miss") \($0)\"}\n" }.joined()
        }
        let log = try XCTUnwrap(DocumentModel(text: text(1...20)).log)
        log.keyword = "hit"
        log.nearbyLines = 2
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [5, 6, 7, 8, 9, 12, 13, 14, 15, 16, 19, 20])
        XCTAssertEqual(log.matchingEntries.map(\.id), [7, 14])
        XCTAssertTrue(log.isNearbyLine(8))
        XCTAssertFalse(log.isNearbyLine(14))
        var count = 20
        for (first, last) in [(21, 21), (21, 24), (25, 25), (26, 40), (38, 43), (3, 9)] {
            log.replaceRecords(from: first, with: NDJSONParser().parse(Data(text(first...last).utf8), firstLine: first))
            count = last
            let matches = (1...count).filter { $0 % 7 == 0 }
            XCTAssertEqual(log.matchingEntries.map(\.id), matches)
            let shown = (1...count).filter { line in matches.contains { abs($0 - line) <= 2 } }
            XCTAssertEqual(log.visibleEntries.map(\.id), shown, "after \(first) to \(last)")
        }
        log.nearbyLines = 0
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [7])
        XCTAssertFalse(log.isNearbyLine(8))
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

    func testLimitsTimeAndKeepsResultsWhileTheTimeIsInvalid() async throws {
        let log = try XCTUnwrap(DocumentModel(text: """
        10:04:59 INFO early
        10:05:00 INFO first
        10:10:59 ERROR last
        10:11:00 INFO late
        """).log)
        log.startTime = "10:05"
        log.endTime = "10:10"
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
        log.endTime = "10:1"
        await log.waitForFilter()
        XCTAssertEqual(log.timeError?.side, .end)
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
        log.endTime = ""
        log.toggle(.error)
        await log.waitForFilter()
        XCTAssertNil(log.timeError)
        XCTAssertEqual(log.visibleEntries.map(\.id), [3])
        log.toggle(.error)
        log.startTime = ""
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.count, 4)
    }

    func testAppliesTheTimeRangeToNewLines() async throws {
        let log = try XCTUnwrap(DocumentModel(text: "10:05:00 INFO first\n10:05:01 INFO second\n").log)
        log.startTime = "10:05"
        log.endTime = "10:05"
        await log.waitForFilter()
        log.replaceRecords(from: 3, with: NDJSONParser().parse(
            Data("    at Api.run\n10:06:00 INFO late\n".utf8),
            firstLine: 3
        ))
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 2, 3])
    }

    func testOffersFieldsOfTheSelectedAndNewLines() throws {
        let common = (0..<1_201).map { #"{"msg":"\#($0)","id":\#($0)}"# }
        let lines = common + [#"{"msg":"last","rare":true}"#]
        let log = try XCTUnwrap(DocumentModel(text: lines.joined(separator: "\n")).log)
        XCTAssertEqual(log.columnChoices.map(\.name), ["id"])
        log.selection = 1_202
        XCTAssertEqual(log.columnChoices.map(\.name), ["id", "rare"])
        log.setColumn(LogField(path: ["rare"]), isShown: true)
        log.selection = nil
        XCTAssertEqual(log.columnChoices.map(\.name), ["id", "rare"])
        let short = try XCTUnwrap(DocumentModel(text: "{\"a\":1}\n{\"a\":2}").log)
        short.replaceRecords(from: 3, with: NDJSONParser().parse(Data("{\"b\":1}".utf8), firstLine: 3))
        XCTAssertEqual(short.fields.map(\.name), ["a", "b"])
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
