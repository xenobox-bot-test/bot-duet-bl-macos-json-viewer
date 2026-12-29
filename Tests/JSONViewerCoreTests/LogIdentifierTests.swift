import XCTest
@testable import JSONViewerCore

final class LogIdentifierTests: XCTestCase {
    private func identifiers(_ line: String) -> [String] {
        let entries = LogEntry.entries(from: NDJSONParser().parse(line))
        return (entries.first.map(LogIdentifier.identifiers) ?? []).map { "\($0.name ?? "-")=\($0.value)" }
    }

    func testFindsIdentifiersInFields() {
        XCTAssertEqual(
            identifiers(#"{"level":"info","traceId":"4bf92f3577b34da6","user":{"id":10452,"valid":"true"},"paid":"yes!","id":7,"msg":"order_id=A-1009 done"}"#),
            ["traceId=4bf92f3577b34da6", "id=10452", "order_id=A-1009"]
        )
        XCTAssertEqual(identifiers(#"{"msg":"ok","request.id":"/re/x","note_id":"two words"}"#), [])
    }

    func testFindsIdentifiersInText() {
        XCTAssertEqual(
            identifiers("20:00:01 ERROR [worker] requestId: req-88f1 job 7c9e6679-7425-40de-944b-e07fc1f90ae7 failed"),
            ["requestId=req-88f1", "-=7c9e6679-7425-40de-944b-e07fc1f90ae7"]
        )
        XCTAssertEqual(identifiers("20:00:01 INFO commit 2ef7bde608ce5404 at 0x10, 123456789012 deadbeefcafe"), ["-=2ef7bde608ce5404"])
        XCTAssertEqual(identifiers("20:00:01 INFO invalid: yes, paid=true"), [])
    }

    func testKnowsNamesOfIdentifiers() {
        for name in ["id", "ID", "userId", "traceID", "span_id", "x-request-id", "REQUEST_ID", "sessionid"] {
            XCTAssertTrue(LogIdentifier.isIdentifierName(name), name)
        }
        for name in ["paid", "valid", "GUID", "android", "idle", ""] {
            XCTAssertFalse(LogIdentifier.isIdentifierName(name), name)
        }
    }
}
