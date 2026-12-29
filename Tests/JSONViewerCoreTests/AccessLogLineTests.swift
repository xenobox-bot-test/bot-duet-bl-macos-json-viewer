import XCTest
@testable import JSONViewerCore

final class AccessLogLineTests: XCTestCase {
    func testReadsRequestsAsFields() throws {
        let text = #"""
        203.0.113.7 - mina [29/Dec/2026:05:50:07 +0900] "GET /items?q=a b HTTP/1.1" 200 5120 "https://example.com/" "Mozilla/5.0 (Macintosh)"
        ::1 - - [29/Dec/2026:05:50:08 +0900] "POST /pay HTTP/2.0" 502 0 "-" "say \"hi\"" rt=0.120 uct="0.001"
        example.com:443 10.0.0.2 - - [29/Dec/2026:05:50:09 +0900] "GET / HTTP/1.1" 404 - "-" "-" 0.004 pipe
        10.0.0.3 - - [29/Dec/2026:05:50:10 +0900] "\x16\x03\x01" 400 157
        web-1  | 10.0.0.4 - - [29/Dec/2026:05:50:11 +0900] "HEAD /health HTTP/1.1" 204 0
        """#
        let records = NDJSONParser().parse(text)
        XCTAssertEqual(records.map(\.jsonText), [
            #"{"time":"29/Dec/2026:05:50:07 +0900","level":"info","message":"GET /items?q=a b 200","client":"203.0.113.7","user":"mina","method":"GET","path":"/items?q=a b","protocol":"HTTP/1.1","status":200,"bytes":5120,"referrer":"https://example.com/","agent":"Mozilla/5.0 (Macintosh)"}"#,
            #"{"time":"29/Dec/2026:05:50:08 +0900","level":"error","message":"POST /pay 502","client":"::1","method":"POST","path":"/pay","protocol":"HTTP/2.0","status":502,"bytes":0,"agent":"say \"hi\"","rt":0.120,"uct":"0.001"}"#,
            #"{"time":"29/Dec/2026:05:50:09 +0900","level":"warning","message":"GET / 404","host":"example.com:443","client":"10.0.0.2","method":"GET","path":"/","protocol":"HTTP/1.1","status":404,"other":"0.004 pipe"}"#,
            #"{"time":"29/Dec/2026:05:50:10 +0900","level":"warning","message":"\\x16\\x03\\x01 400","client":"10.0.0.3","status":400,"bytes":157}"#,
            #"{"service":"web-1","time":"29/Dec/2026:05:50:11 +0900","level":"info","message":"HEAD /health 204","client":"10.0.0.4","method":"HEAD","path":"/health","protocol":"HTTP/1.1","status":204,"bytes":0}"#,
        ])
        let entries = LogEntry.entries(from: records)
        XCTAssertEqual(entries.map(\.level), [.info, .error, .warning, .warning, .info])
        XCTAssertEqual(entries.compactMap(\.time).count, 5)
        XCTAssertEqual(entries[0].message, "GET /items?q=a b 200")
    }

    func testLeavesOtherTextAlone() {
        for line in [
            "a b c [29/Dec/2026:05:50:07 +0900] ready", "a b c [note] \"GET /\" 200 1", "a b [29/Dec/2026:05:50:07 +0900] \"GET /\" 200 1",
            "a - - [29/Dec/2026:05:50:07 +0900] \"GET / 200 1", "a - - [29/Dec/2026:05:50:07 +0900] \"GET /\" 999 1",
            "a - - [29/Dec/2026:05:50:07 +0900] \"GET /\" 200", "a - - [29/Dec/2026:05:50:07 +0900] \"GET /\" 200 big", "a - - [", "a - -"
        ] {
            XCTAssertNil(NDJSONParser().parse(line).first?.value, line)
        }
    }
}
