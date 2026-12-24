import XCTest
@testable import JSONViewerCore

final class LogFieldTests: XCTestCase {
    private func entries(_ text: String) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(text))
    }

    func testListsFieldsWithoutTheOnesAlreadyShown() {
        let entries = entries("""
        {"time":"10:00:01","level":"info","msg":"one","http":{"status":200,"timing":{"db":3}},"event":"start"}
        plain text
        {"ts":"10:00:02","severity":"error","message":"two","http":{"status":504},"level":"custom","user":null}
        """)
        XCTAssertEqual(
            LogField.fields(in: entries).map(\.name),
            ["http.status", "http.timing.db", "event", "level", "user"]
        )
        XCTAssertEqual(LogField.fields(in: entries, limit: 2).count, 2)
        XCTAssertTrue(LogField.fields(in: self.entries("plain\ntext")).isEmpty)
    }

    func testShowsValuesAsText() {
        let entry = entries("""
        {"a.b":1.50,"list":["x",2,true],"mixed":[1,[2]],"empty":[],"object":{"k":{"l":{"m":{"n":1}}}},"none":null}
        """)[0]
        func text(_ path: String...) -> String? { LogField(path: path).text(in: entry) }
        XCTAssertEqual(text("a.b"), "1.50")
        XCTAssertEqual(text("list"), "x, 2, true")
        XCTAssertEqual(text("mixed"), "2 items")
        XCTAssertEqual(text("empty"), "")
        XCTAssertEqual(text("object"), "1 field")
        XCTAssertEqual(text("none"), "null")
        XCTAssertNil(text("missing", "deeper"))
        XCTAssertEqual(LogField.fields(of: entry).last { $0.path[0] == "object" }?.name, "object.k.l.m")
    }

    func testSamplesAcrossTheWholeLog() {
        let lines = (0..<5_000).map { $0 < 4_000 ? #"{"early":1}"# : #"{"late":1}"# }
        XCTAssertEqual(LogField.fields(in: entries(lines.joined(separator: "\n"))).map(\.name), ["early", "late"])
    }
}
