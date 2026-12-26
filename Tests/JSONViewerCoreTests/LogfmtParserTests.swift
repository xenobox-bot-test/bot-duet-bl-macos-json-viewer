import XCTest
@testable import JSONViewerCore

final class LogfmtParserTests: XCTestCase {
    func testReadsFields() throws {
        let line = #"time=2026-12-24T20:00:01Z level=error msg="payment \"A\" failed\n" status=500 took=1.5ms ok=false id=007 empty= path=/api?x=1 http.code=-2"#
        let record = try XCTUnwrap(NDJSONParser().parse(line).first)
        XCTAssertEqual(
            record.jsonText,
            #"{"time":"2026-12-24T20:00:01Z","level":"error","msg":"payment \"A\" failed\n","status":500,"took":"1.5ms","ok":false,"id":"007","empty":"","path":"/api?x=1","http.code":-2}"#
        )
        XCTAssertEqual(record.rawText, line)
        let entry = LogEntry(record: record)
        XCTAssertEqual(entry.level, .error)
        XCTAssertEqual(entry.timestamp, "2026-12-24T20:00:01Z")
        XCTAssertNotNil(entry.time)
        XCTAssertEqual(entry.message, "payment \"A\" failed\n")
    }

    func testLeavesOtherTextAlone() {
        for line in [
            "level=info", "a=1 b=2", "level=info ready", "api | level=info msg=a", "level=info msg=\"open", "level=info msg=a\"b",
            "PATH=/usr/bin:/bin", "20:00:01 level=info msg=a", "x == y level=info", "level=info msg=\"a\"b",
        ] {
            XCTAssertNil(NDJSONParser().parse(line).first?.value, line)
        }
    }

    func testOpensAsLog() throws {
        let text = "level=info msg=start\nlevel=warn msg=\"slow query\" ms=812\n"
        guard case .lines(let records) = try ViewerDocument(data: Data(text.utf8)) else { return XCTFail("not lines") }
        let entries = LogEntry.entries(from: records)
        XCTAssertEqual(entries.map(\.message), ["start", "slow query"])
        XCTAssertEqual(entries.map(\.level), [.info, .warning])
        XCTAssertEqual(records[1].value?["ms"], .number(JSONNumber(literal: "812")))
    }
}
