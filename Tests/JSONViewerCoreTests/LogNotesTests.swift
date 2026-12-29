import XCTest
@testable import JSONViewerCore

final class LogNotesTests: XCTestCase {
    func testWritesMarkedLinesAsMarkdown() {
        let entries = LogEntry.entries(from: NDJSONParser().parse("""
        {"time":"10:05:01","level":"error","msg":"no `space` left"}
        {"msg":"retry"}
        """))
        let notes = LogNotes(of: entries, notes: [1: " disk full \nsince noon ", 9: "other"], named: "api.log")
        XCTAssertEqual(notes.markdown, """
        **api.log**

        - 10:05:01 ERROR `no 'space' left` (line 1)
          disk full  since noon
        - `retry` (line 2)

        """)
    }
}
