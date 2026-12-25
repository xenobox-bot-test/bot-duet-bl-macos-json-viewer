import XCTest
@testable import JSONViewerCore

final class LogExportTests: XCTestCase {
    func testWritesTheOriginalText() {
        let lines = ["{ \"level\" : \"error\", \"msg\":\"\\ud55c글\" }", "\u{1B}[31mERROR\u{1B}[0m failed", "\tat Api.run"]
        let entries = LogEntry.entries(from: NDJSONParser().parse(lines.joined(separator: "\r\n\n")))
        let export = LogExport(entries: entries)
        XCTAssertEqual(export.text, lines.joined(separator: "\n"))
        XCTAssertEqual(export.data, Data((lines.joined(separator: "\n") + "\n").utf8))
        XCTAssertTrue(LogExport(entries: []).data.isEmpty)
    }

    func testSuggestsAName() {
        let names = [
            "server.log": "server-filtered.log",
            "server.log.1": "server-filtered.log",
            "events.v2.ndjson": "events.v2-filtered.ndjson",
            "system": "system-filtered.log",
            "server.log.2.gz": "server-filtered.log"
        ]
        for (source, expected) in names { XCTAssertEqual(LogExport.fileName(for: source), expected) }
        XCTAssertEqual(LogExport.fileName(for: nil), "log-filtered.log")
    }
}
