import XCTest
@testable import JSONViewerCore

final class PlainTextLogTests: XCTestCase {
    private func entries(_ text: String) -> [LogEntry] {
        LogEntry.entries(from: NDJSONParser().parse(text))
    }

    private func assertLine(
        _ text: String,
        _ timestamp: String?,
        _ level: LogLevel?,
        _ message: String? = nil,
        line: UInt = #line
    ) {
        let parsed = PlainLogLine(text)
        XCTAssertEqual(parsed.timestamp, timestamp, line: line)
        XCTAssertEqual(parsed.level, level, line: line)
        XCTAssertEqual(parsed.message, message ?? text, line: line)
    }

    func testReadsLeadingTimestamps() {
        assertLine("2026-12-24 20:00:01,123 INFO boot", "2026-12-24 20:00:01,123", .info, "INFO boot")
        assertLine("2026-12-24T20:00:01.5Z error: 실패", "2026-12-24T20:00:01.5Z", .error, "error: 실패")
        assertLine("2026-12-24T20:00:01+09:00 ready", "2026-12-24T20:00:01+09:00", nil, "ready")
        assertLine("2026-12-24 20:00:01 +0900 ready", "2026-12-24 20:00:01 +0900", nil, "ready")
        assertLine("2026-12-24 20:00:01.5+09 LOG:  ready", "2026-12-24 20:00:01.5+09", nil, "LOG:  ready")
        assertLine("2026/12/24 20:00:01 [warn] 7#0: slow", "2026/12/24 20:00:01", .warning, "[warn] 7#0: slow")
        assertLine("[2026-12-24 20:00:01] app.DEBUG: go", "2026-12-24 20:00:01", .debug, "app.DEBUG: go")
        assertLine("20:00:01.250 [main] WARN  c.App - slow", "20:00:01.250", .warning, "[main] WARN  c.App - slow")
        assertLine("Dec  4 20:00:01 mac app[3]: ERROR down", "Dec  4 20:00:01", .error, "mac app[3]: ERROR down")
        assertLine(
            "[Thu Dec 24 20:00:01.5 2026] [core:error] down",
            "Thu Dec 24 20:00:01.5 2026", .error, "[core:error] down"
        )
    }

    func testReadsTimestampsInsideTheLine() {
        assertLine("[INFO] 2026-12-24 20:00:01 boot", "2026-12-24 20:00:01", .info)
        assertLine("WARN [2026-12-24T20:00:01Z] slow", "2026-12-24T20:00:01Z", .warning)
        assertLine("::1 - - [24/Dec/2026:20:00:01 +0900] \"GET /\" 200", "24/Dec/2026:20:00:01 +0900", nil)
    }

    func testIgnoresNumbersThatOnlyLookLikeTimes() {
        for text in ["2026-12-24", "2026-12-24 is a date", "00:1a:2b:3c:4d:5e", "12:34:56:78:9a:bc", "20:00", "1234567890", "Dec 24"] {
            assertLine(text, nil, nil)
        }
    }

    func testReadsLevelsOnlyWhereALevelIsWritten() {
        assertLine("error: missing file", nil, .error)
        assertLine("Warning: slow", nil, .warning)
        assertLine("[ info ] ready", nil, .info)
        assertLine("<warn> weak signal", nil, .warning)
        assertLine("time=now level=debug msg=\"no error here\"", nil, .debug)
        assertLine("lvl=\"crit\" down", nil, .fatal)
        assertLine("20:00:01 info\tready", "20:00:01", .info, "info\tready")
        for text in ["just an Error mention", "no errors found", "set MAX_ERROR_COUNT to 3", "ValueError: bad", "<p>error</p>", "ok 한글 오류"] {
            assertLine(text, nil, nil)
        }
    }

    func testRemovesColorCodes() {
        assertLine("\u{1B}[2m20:00:01\u{1B}[0m \u{1B}[1;31mERROR\u{1B}[0m 실패", "20:00:01", .error, "ERROR 실패")
        assertLine("\u{1B}[32minfo\u{1B}[39m: ready\u{1B}[", nil, .info, "info: ready")
    }

    func testKeepsFollowingLinesWithTheirEntry() {
        let entries = entries("""
        20:00:01 ERROR failed
        Traceback (most recent call last):
          File "app.py", line 3
        ValueError: bad

        20:00:02 INFO ready
        {"level":"warn","msg":"json"}
            indented
        plain
        """)
        XCTAssertEqual(entries.map(\.id), [1, 2, 3, 4, 6, 7, 8, 9])
        XCTAssertEqual(entries.map(\.level), [.error, .error, .error, .error, .info, .warning, .warning, nil])
        XCTAssertEqual(entries.map(\.isContinuation), [false, true, true, true, false, false, true, false])
        XCTAssertEqual(LogFilter(levels: [.error]).apply(to: entries).map(\.id), [1, 2, 3, 4])
        let records = entries.map(\.record)
        let first = LogEntry.entries(from: Array(records.prefix(2)))
        XCTAssertEqual(first + LogEntry.entries(from: Array(records.dropFirst(2)), after: first.last), entries)
    }

    func testKeepsOnlyIndentedLinesTogetherWithoutTimestamps() {
        let entries = entries("ERROR failed\n\tat main\nserver listening\n  padded\n  INFO nested")
        XCTAssertEqual(entries.map(\.level), [.error, .error, nil, nil, .info])
        XCTAssertEqual(entries.map(\.isContinuation), [false, true, false, true, false])
    }

    func testChoosesFormatFromFileName() {
        let expected: [String: ViewerDocument.Format] = [
            "server.log": .lines, "server.log.1": .lines, "server.LOG.2026-12-24": .lines, "nohup.out": .lines,
            "notes.txt": .text, "syslog": .text, "server.log.gz": .automatic, "data.json": .automatic, "log.json": .automatic,
            "users.csv": .csv, "users.TSV": .csv, "deploy.yaml": .yaml, "ci.YML": .yaml, "Info.plist": .propertyList,
            "Cargo.toml": .toml, "Cargo.lock": .toml, "yarn.lock": .automatic,
            "php.ini": .settings, ".env": .settings, ".env.local": .settings, "app.properties": .settings, ".gitconfig": .settings,
            "pom.xml": .xml, "Main.storyboard": .xml
        ]
        for (name, format) in expected {
            XCTAssertEqual(ViewerDocument.Format(fileName: name), format, name)
        }
    }

    private func lineCount(_ text: String, _ format: ViewerDocument.Format) -> Int? {
        guard case .lines(let records)? = try? ViewerDocument(data: Data(text.utf8), format: format) else { return nil }
        return records.count
    }

    func testOpensTextThatIsNotJSON() throws {
        XCTAssertEqual(lineCount("server started\nlistening", .text), 2)
        XCTAssertEqual(lineCount("[2026-12-24 20:00:01] go\n[2026-12-24 20:00:02] stop", .text), 2)
        XCTAssertEqual(lineCount("20:00:01 one\n20:00:02 two", .automatic), 2)
        XCTAssertNil(lineCount("server started\nlistening", .automatic))
        XCTAssertNil(lineCount("{\"level\":\"ERROR\",}", .text))
        XCTAssertNil(lineCount("[1, 2", .text))
        XCTAssertNil(lineCount("ab\0cd", .text))
        XCTAssertEqual(try ViewerDocument(data: Data("{\"a\":1}".utf8), format: .text).rootValue.childCount, 1)
    }
}
