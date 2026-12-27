import XCTest
@testable import JSONViewerCore

final class RotatedLogsTests: XCTestCase {
    private func entries(_ text: String) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(Data(text.utf8)))
    }

    func testFindsNumberedFilesFromTheOldest() {
        let names = ["app.log", "app.log.1", "app.log.10.gz", "app.log.2.gz", "app.log.2", "worker.log.1", "app.log.bak", "app.json"]
        XCTAssertEqual(RotatedLogs.names(rotatedWith: "app.log", in: names), ["app.log.10.gz", "app.log.2", "app.log.1", "app.log"])
        XCTAssertEqual(RotatedLogs.names(rotatedWith: "app.log.2.gz", in: names), ["app.log.10.gz", "app.log.2.gz", "app.log.1", "app.log"])
        XCTAssertEqual(RotatedLogs.names(rotatedWith: "syslog", in: ["syslog.1", "syslog", "syslog.2.gz", "kern.log"]), ["syslog.2.gz", "syslog.1", "syslog"])
        XCTAssertEqual(RotatedLogs.names(rotatedWith: "api.log", in: names), ["api.log"])
    }

    func testFindsDatedFilesFromTheOldest() {
        XCTAssertEqual(
            RotatedLogs.names(rotatedWith: "app.log", in: ["app.log-20261227.gz", "app.log-20261225", "app.log", "app.log.1"]),
            ["app.log-20261225", "app.log-20261227.gz", "app.log.1", "app.log"]
        )
        XCTAssertEqual(
            RotatedLogs.names(rotatedWith: "app-2026-12-27.log", in: ["app-2026-12-27.2.log", "app-2026-12-26.log", "app-2026-12-27.log", "job-2026-12-27.log"]),
            ["app-2026-12-26.log", "app-2026-12-27.log", "app-2026-12-27.2.log"]
        )
        XCTAssertEqual(
            RotatedLogs.names(rotatedWith: "server.log", in: ["server.log.2026-12-27-10", "server.log.2026-12-27-09"]),
            ["server.log.2026-12-27-09", "server.log.2026-12-27-10", "server.log"]
        )
        XCTAssertEqual(
            RotatedLogs.names(rotatedWith: "server-2026-12-27", in: ["server-2026-12-26", "server-2026-12-27", "server-2026-11-30"]),
            ["server-2026-11-30", "server-2026-12-26", "server-2026-12-27"]
        )
    }

    func testJoinsFilesInTheOrderOfTheirDates() {
        let joined = RotatedLogs.joined([
            entries("2026-12-27 10:00:00 INFO third\n"),
            [],
            entries("2026-12-26 10:00:00 INFO first\n\tat second\n")
        ])
        XCTAssertEqual(joined.order, [2, 1, 0])
        XCTAssertEqual(joined.entries.map(\.id), [1, 2, 3])
        XCTAssertEqual(joined.entries.map(\.source), [0, 0, 2])
        XCTAssertEqual(joined.entries.map(\.record.rawText), ["2026-12-26 10:00:00 INFO first", "\tat second", "2026-12-27 10:00:00 INFO third"])
    }

    func testKeepsTheOrderOfNamesWithoutDates() {
        let joined = RotatedLogs.joined([entries("23:00:00 INFO a\n"), entries("01:00:00 INFO b\n"), entries("no time\n")])
        XCTAssertEqual(joined.order, [0, 1, 2])
        XCTAssertEqual(joined.entries.map(\.record.rawText), ["23:00:00 INFO a", "01:00:00 INFO b", "no time"])
    }
}
