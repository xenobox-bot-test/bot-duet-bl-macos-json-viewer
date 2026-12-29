import XCTest
@testable import JSONViewerCore

final class SyslogLineTests: XCTestCase {
    func testReadsSystemLogsAsFields() {
        let text = #"""
        Dec 29 05:50:07 mac sshd[811]: Failed password for mina
        Dec  9 05:50:08 web-1 app: error: disk is full
        <11>Dec 29 05:50:09 10.0.0.2 cron[7]: job done
        2026-12-29T05:50:10.250+09:00 web-1 nginx[12]: ready
        <165>1 2026-12-29T05:50:11Z web-1 api 42 ID47 [a@1 x="1\"]" y="2"][b@1] started
        <14>1 - - api - - - {"msg":"json","level":"debug"}
        Dec 29 05:50:12 mac api[9]: level=warn msg="slow query" ms=812
        """#
        let records = NDJSONParser().parse(text)
        XCTAssertEqual(records.map(\.jsonText), [
            #"{"time":"Dec 29 05:50:07","message":"sshd[811]: Failed password for mina","host":"mac","process":"sshd","pid":811}"#,
            #"{"time":"Dec  9 05:50:08","level":"error","message":"app: error: disk is full","host":"web-1","process":"app"}"#,
            #"{"time":"Dec 29 05:50:09","level":"error","message":"cron[7]: job done","host":"10.0.0.2","process":"cron","pid":7}"#,
            #"{"time":"2026-12-29T05:50:10.250+09:00","message":"nginx[12]: ready","host":"web-1","process":"nginx","pid":12}"#,
            #"{"time":"2026-12-29T05:50:11Z","level":"info","message":"api[42]: started","host":"web-1","process":"api","pid":42,"msgid":"ID47","data":"[a@1 x=\"1\\\"]\" y=\"2\"][b@1]"}"#,
            #"{"process":"api","msg":"json","level":"debug"}"#,
            #"{"time":"Dec 29 05:50:12","host":"mac","process":"api","pid":9,"level":"warn","msg":"slow query","ms":812}"#,
        ])
        let entries = LogEntry.entries(from: records)
        XCTAssertEqual(entries.map(\.level), [nil, .error, .error, nil, .info, .debug, .warning])
        XCTAssertEqual(entries[6].message, "slow query")
        XCTAssertEqual(entries.compactMap(\.timestamp).count, 6)
    }

    func testLeavesOtherTextAlone() {
        for line in [
            "Dec 29 05:50:07 mac", "Dec 29 05:50:07 mac app[x]: a", "Dec 29 05:50:07 mac app[1] ready", "Dec 29 05:50:07 mac app:ready",
            "2026-12-29 05:50:07 main worker: done", "2026-12-29 05:50:07 INFO boot[12]: ready", "05:50:07 mac app[1]: a",
            "<11>", "<999>Dec 29 05:50:07 mac app[1]: a", "<p>text</p>", "<11>1 yesterday a b c d - text", "<11>1 - a b c d [open"
        ] {
            XCTAssertNil(NDJSONParser().parse(line).first?.value, line)
        }
    }
}
