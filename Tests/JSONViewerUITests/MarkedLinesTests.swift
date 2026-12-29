import XCTest
@testable import JSONViewerCore
@testable import JSONViewerUI

@MainActor
final class MarkedLinesTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "MarkedLinesTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    private func write(_ lines: [String], to url: URL) throws {
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url)
    }

    private func makeLog(_ lines: [String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("server.log")
        try write(lines, to: url)
        return url
    }

    func testKeepsMarksOfLinesThatDidNotChange() async throws {
        let defaults = try makeDefaults()
        var lines = (1...5).map { "20:00:0\($0) INFO line \($0)" }
        let url = try makeLog(lines)
        let first = DocumentModel(markedLines: MarkedLines(defaults: defaults))
        await first.open(url)
        for line in [2, 4, 5] { first.log?.toggleMark(of: line) }
        first.log?.toggleMark(of: 5)
        lines[3] = "20:00:04 INFO another line"
        lines.append("20:00:06 INFO line 6")
        try write(lines, to: url)
        let second = DocumentModel(markedLines: MarkedLines(defaults: defaults))
        await second.open(url)
        XCTAssertEqual(second.log?.marks, [2])
        second.log?.toggleMark(of: 6)
        await second.reload()
        XCTAssertEqual(second.log?.marks, [2, 6])
        second.log?.removeAllMarks()
        await second.reload()
        XCTAssertEqual(second.log?.marks, [])
    }

    func testKeepsNotesOfMarkedLines() async throws {
        let defaults = try makeDefaults()
        let url = try makeLog(["20:00:01 INFO ready", "20:00:02 ERROR no space left", "\tat main", "20:00:03 INFO retry"])
        let first = DocumentModel(markedLines: MarkedLines(defaults: defaults))
        await first.open(url)
        first.log?.setNote("not marked", for: 1)
        for line in [2, 4] { first.log?.toggleMark(of: line) }
        first.log?.setNote("disk was full\nsince noon", for: 2)
        first.log?.setNote("gone", for: 4)
        first.log?.toggleMark(of: 4)
        first.log?.toggleMark(of: 4)
        let second = DocumentModel(markedLines: MarkedLines(defaults: defaults))
        await second.open(url)
        let log = try XCTUnwrap(second.log)
        XCTAssertEqual(log.marks, [2, 4])
        XCTAssertEqual(log.markNotes, [2: "disk was full\nsince noon"])
        XCTAssertEqual(log.notes(named: "server.log").lines.map(\.note), ["disk was full since noon", ""])
        log.levels = [.info]
        await log.waitForFilter()
        await log.showMark(2)
        XCTAssertEqual(log.selection, 2)
        XCTAssertEqual(log.visibleEntries.count, 4)
        log.setNote("", for: 2)
        XCTAssertEqual(log.markNotes, [:])
    }

    func testForgetsTheOldestFiles() throws {
        let defaults = try makeDefaults()
        let markedLines = MarkedLines(defaults: defaults)
        let entries = LogEntry.entries(from: NDJSONParser().parse(Data("20:00:01 INFO one\n".utf8)))
        let urls = (0...MarkedLines.fileLimit).map { URL(fileURLWithPath: "/logs/\($0).log") }
        for url in urls { markedLines.save([1], in: entries, of: url) }
        let restored = MarkedLines(defaults: defaults)
        XCTAssertEqual(restored.marks(in: entries, of: urls[0]).lines, [])
        XCTAssertEqual(restored.marks(in: entries, of: urls[1]).lines, [1])
        XCTAssertEqual(restored.marks(in: [], of: urls[1]).lines, [])
    }
}
