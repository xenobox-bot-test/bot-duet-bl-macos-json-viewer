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
            "level=info", "a=1 b=2", "level=info ready", "api | ready", "api| level=info msg=a", "a | {\"b\":", "| {}", "1 | 2", "level=info msg=\"open", "level=info msg=a\"b",
            "PATH=/usr/bin:/bin", "20:00:01 level=info msg=a", "x == y level=info", "level=info msg=\"a\"b",
        ] {
            XCTAssertNil(NDJSONParser().parse(line).first?.value, line)
        }
    }

    func testReadsLinesOfDockerCompose() throws {
        let text = """
        api-1     | {"level":"info","msg":"start"}
        worker-1  | level=error msg="job failed" ms=12
        db-1      | {"service":"postgres","level":"warn","msg":"slow"}
        db-1      | ready to accept connections
        """
        let records = NDJSONParser().parse(text)
        XCTAssertEqual(records.map(\.jsonText), [
            #"{"service":"api-1","level":"info","msg":"start"}"#,
            #"{"service":"worker-1","level":"error","msg":"job failed","ms":12}"#,
            #"{"service":"postgres","level":"warn","msg":"slow"}"#,
            nil,
        ])
        XCTAssertEqual(LogEntry.entries(from: records).map(\.level), [.info, .error, .warning, nil])
        XCTAssertEqual(records[0].rawText, #"api-1     | {"level":"info","msg":"start"}"#)
    }

    func testReadsLinesThatStartWithATime() {
        let text = """
        2026-12-26T22:00:00.123456789Z {"level":"info","msg":"start"}
        2026-12-26 22:00:01,250 level=error msg="job failed"
        api-1  | 2026-12-26T22:00:02Z {"level":"warn","msg":"slow"}
        2026-12-26T22:00:03Z {"ts":"2026-12-26T21:59:59Z","msg":"late"}
        2026-99-99T22:00:04Z {"msg":"wrong date"}
        2026-12-26T22:00:05Z ERROR disk is full
        2026-12-26T22:00:06Z [1,2]
        2026-12-26T22:00:07Z
        """
        let records = NDJSONParser().parse(text)
        XCTAssertEqual(records.map(\.jsonText), [
            #"{"time":"2026-12-26T22:00:00.123456789Z","level":"info","msg":"start"}"#,
            #"{"time":"2026-12-26 22:00:01,250","level":"error","msg":"job failed"}"#,
            #"{"service":"api-1","time":"2026-12-26T22:00:02Z","level":"warn","msg":"slow"}"#,
            #"{"ts":"2026-12-26T21:59:59Z","msg":"late"}"#,
            nil, nil, nil, nil,
        ])
        let entries = LogEntry.entries(from: records)
        XCTAssertEqual(entries.map(\.level), [.info, .error, .warning, nil, nil, .error, nil, nil])
        XCTAssertEqual(entries.prefix(3).filter { $0.time != nil }.count, 3)
    }

    func testReadsJSONAtTheEndOfTextLines() throws {
        let text = """
        2026-12-26 22:00:00,123 INFO  [main] c.e.Api - request done {"status":200,"ms":12}
        java.lang.IllegalStateException: closed
        [2026-12-26T22:00:01Z] ERROR payment failed: {"level":"fatal","msg":"declined","order":{"id":7}}
        WARN {"queue":9}
        ready {"port":80}
        2026-12-26 22:00:02 INFO empty {}
        2026-12-26 22:00:03 INFO broken {"a":}
        2026-99-99 22:00:04 ERROR wrong date {"a":1}
        """
        let records = NDJSONParser().parse(text)
        XCTAssertEqual(records.map(\.jsonText), [
            #"{"time":"2026-12-26 22:00:00,123","level":"info","message":"INFO  [main] c.e.Api - request done","status":200,"ms":12}"#,
            nil,
            #"{"time":"2026-12-26T22:00:01Z","level":"fatal","msg":"declined","order":{"id":7}}"#,
            #"{"level":"warning","message":"WARN","queue":9}"#,
            nil, nil, nil, nil,
        ])
        let entries = LogEntry.entries(from: records)
        XCTAssertEqual(entries.map(\.level), [.info, .info, .fatal, .warning, nil, .info, .info, .error])
        XCTAssertEqual(entries.map(\.isContinuation), [false, true, false, false, false, false, false, false])
        XCTAssertNotNil(entries[0].time)
        XCTAssertEqual(records[3].rawText, #"WARN {"queue":9}"#)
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
