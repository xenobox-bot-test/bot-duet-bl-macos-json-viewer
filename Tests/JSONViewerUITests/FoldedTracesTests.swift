import AppKit
import JSONViewerCore
import XCTest
@testable import JSONViewerUI

@MainActor
final class FoldedTracesTests: XCTestCase {
    private let lines = [
        "20:00:01 INFO ready",
        "20:00:02 ERROR failed",
        "java.lang.IllegalStateException: closed",
        "\tat com.example.Pool.take(Pool.java:12)",
        "20:00:03 INFO done",
        "20:00:04 ERROR again",
        "\tat com.example.Job.run(Job.java:7)"
    ]

    private func records(_ lines: [String], from first: Int) -> [LogRecord] {
        NDJSONParser().parse(Data((lines.joined(separator: "\n") + "\n").utf8), firstLine: first)
    }

    private func makeLog() throws -> LogModel {
        try XCTUnwrap(DocumentModel(text: lines.joined(separator: "\n") + "\n").log)
    }

    func testFoldsTracesIntoTheirFirstLine() async throws {
        let log = try makeLog()
        log.selection = 4
        log.foldsTraces = true
        XCTAssertEqual(log.selection, 2)
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 2, 5, 6])
        XCTAssertEqual(log.visibleEntries.map { log.traceLines(foldedInto: $0).count }, [0, 2, 0, 1])
        XCTAssertEqual(log.tree?.outline.root.childCount, 3)
        log.keyword = "pool.java"
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2])
        log.nearbyLines = 1
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 2])
        log.nearbyLines = 0
        log.keyword = ""
        log.foldsTraces = false
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.count, 7)
        XCTAssertEqual(log.tree?.outline.root.childCount, 0)
    }

    func testAddsNewLinesToAFoldedTrace() async throws {
        let log = try makeLog()
        log.foldsTraces = true
        log.keyword = "again"
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [6])
        log.replaceRecords(from: 8, with: records(["\tat com.example.Main.main(Main.java:3)", "20:00:05 INFO again"], from: 8))
        XCTAssertEqual(log.visibleEntries.map(\.id), [6, 9])
        XCTAssertEqual(log.changedRow, 0)
        XCTAssertEqual(log.traceLines(foldedInto: log.visibleEntries[0]).count, 2)
        log.keyword = "caused"
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries, [])
        log.replaceRecords(from: 10, with: records(["Caused by: timeout"], from: 10))
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [9])
    }

    func testExportsAndCopiesFoldedLines() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = DocumentModel(text: lines.joined(separator: "\n") + "\n")
        let log = try XCTUnwrap(model.log)
        log.foldsTraces = true
        log.keyword = "failed"
        await log.waitForFilter()
        await model.exportLog(to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), lines[1...3].joined(separator: "\n") + "\n")
        let coordinator = LogTableView.Coordinator(log: log)
        let tableView = NSTableView()
        tableView.addTableColumn(NSTableColumn(identifier: LogTableView.Column.message.identifier))
        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        let cell = coordinator.tableView(tableView, viewFor: tableView.tableColumns[0], row: 0) as? NSTableCellView
        XCTAssertEqual(cell?.textField?.stringValue, "+2  ERROR failed")
    }
}
