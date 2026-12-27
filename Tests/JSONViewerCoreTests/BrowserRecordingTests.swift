import XCTest
@testable import JSONViewerCore

final class BrowserRecordingTests: XCTestCase {
    private let recording = """
    {"log": {"version": "1.2", "entries": [
      {"startedDateTime": "2026-12-27T01:02:03.000Z", "time": 123.456,
       "request": {"method": "GET", "url": "https://api.example.com/v1/items?page=2&q=a%20b"},
       "response": {"status": 200, "content": {"size": 900, "mimeType": "application/json; charset=utf-8"}, "_transferSize": 321},
       "timings": {"wait": 80}},
      {"startedDateTime": "2026-12-27T01:02:04.000Z", "time": -1,
       "request": {"method": "POST", "url": "https://api.example.com"},
       "response": {"status": 0, "content": {"size": -1, "mimeType": ""}, "_error": "net::ERR_FAILED"}},
      {"request": {"method": "GET", "url": "data:text/plain,a"}, "response": {"status": 404}}
    ]}}
    """

    func testListsRequests() throws {
        let recording = try XCTUnwrap(BrowserRecording(JSONParser().parse(recording)))
        XCTAssertEqual(recording.requestCount, 3)
        XCTAssertEqual(recording.failedCount, 2)
        let expected = """
        [{"started":"2026-12-27T01:02:03.000Z","method":"GET","status":200,"host":"api.example.com","path":"/v1/items?page=2&q=a b",\
        "type":"application/json","ms":123.5,"waitMs":80,"size":321,"error":null},\
        {"started":"2026-12-27T01:02:04.000Z","method":"POST","status":0,"host":"api.example.com","path":"/",\
        "type":"","ms":null,"waitMs":null,"size":null,"error":"net::ERR_FAILED"},\
        {"started":null,"method":"GET","status":404,"host":"","path":"data:text/plain,a",\
        "type":null,"ms":null,"waitMs":null,"size":null,"error":null}]
        """
        XCTAssertEqual(recording.requestList, try JSONParser().parse(expected))
        XCTAssertEqual(JSONTable(recording.requestList)?.columns.map(\.name).prefix(3), ["started", "method", "status"])
    }

    func testReadsOnlyRecordings() throws {
        for text in ["[]", "{\"log\":{\"entries\":[]}}", "{\"log\":{\"entries\":[{\"message\":\"a\"}]}}", "{\"log\":\"entries\"}"] {
            XCTAssertNil(BrowserRecording(try JSONParser().parse(text)), text)
        }
    }
}
