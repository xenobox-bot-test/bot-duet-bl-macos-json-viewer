import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class LogGroupTests: XCTestCase {
    private var window: NSWindow?

    private let text = """
    20:00:01 INFO ready
    20:00:02 ERROR order 1 failed
    20:00:03 ERROR order 22 failed
    20:00:04 INFO done

    """

    override func tearDown() async throws {
        window?.close()
    }

    private func makeModel() async throws -> (DocumentModel, LogModel) {
        let model = DocumentModel(text: text)
        let log = try XCTUnwrap(model.log)
        XCTAssertTrue(log.groups.isEmpty)
        log.showsGroups = true
        await log.waitForSummaries()
        return (model, log)
    }

    private func table(in view: NSView?) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view?.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    private func showTable(_ model: DocumentModel) throws -> NSTableView {
        NSApplication.shared.setActivationPolicy(.regular)
        let size = NSSize(width: 820, height: 420)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 120), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: ContentView(model: model).frame(width: size.width, height: size.height)
        )
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        EventPump.run(for: 0.5)
        return try XCTUnwrap(table(in: window.contentView))
    }

    private func text(_ table: NSTableView, row: Int) -> [String] {
        (0..<table.numberOfColumns).map { column in
            (table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? ""
        }
    }

    func testShowsGroupsAndTheirLatestLine() async throws {
        let (model, log) = try await makeModel()
        let table = try showTable(model)
        XCTAssertEqual(table.tableColumns.map(\.title), ["Count", "Level", "First", "Last", "Message"])
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(text(table, row: 0), ["2", "ERROR", "20:00:02", "20:00:03", "ERROR order # failed"])
        table.selectRowIndexes([0], byExtendingSelection: false)
        XCTAssertEqual(log.selection, 3)
        XCTAssertNotNil(log.tree)
    }

    func testDoubleClickShowsLinesOfTheGroup() async throws {
        try XCTSkipUnless(CGPreflightPostEventAccess(), "This Mac does not allow tests to post mouse events")
        let (model, log) = try await makeModel()
        let table = try showTable(model)
        let area = table.rect(ofRow: 0)
        let place = table.convert(NSPoint(x: area.minX + 300, y: area.midY), to: nil)
        let screenPlace = try EventPump.screenPoint(try XCTUnwrap(window).convertPoint(toScreen: place))
        for _ in 0..<2 where log.showsGroups {
            DoubleClick(at: screenPlace).start()
            EventPump.run(for: 2) { !log.showsGroups }
        }
        XCTAssertFalse(log.showsGroups)
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
        log.pattern = nil
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.count, 4)
    }

    func testFollowsFilterAndNewLines() async throws {
        let (_, log) = try await makeModel()
        let added = LogEntry.entries(from: NDJSONParser().parse(Data("20:00:05 INFO ready".utf8), firstLine: 5))
        log.replaceEntries(from: 5, with: added)
        XCTAssertEqual(log.groups.map(\.lines), [[1, 5], [2, 3], [4]])
        log.levels = [.error]
        await log.waitForFilter()
        await log.waitForSummaries()
        XCTAssertEqual(log.groups.map(\.lines), [[2, 3]])
        log.showsGroups = false
        XCTAssertTrue(log.groups.isEmpty)
    }

    func testStaysOpenForTheNextLog() async throws {
        let (model, _) = try await makeModel()
        model.text = "20:00:01 WARN slow 1\n20:00:02 WARN slow 2\n"
        await model.waitForParse()
        let log = try XCTUnwrap(model.log)
        await log.waitForSummaries()
        XCTAssertEqual(log.groups.map(\.pattern.text), ["WARN slow #"])
    }

    func testHidesLinesThatAreAlsoInAnotherLog() async throws {
        let log = try XCTUnwrap(DocumentModel(text: text).log)
        let other = try XCTUnwrap(DocumentModel(text: """
        19:00:01 INFO ready
        19:00:05 ERROR order 7 failed
        \tat com.example.Orders
        19:00:06 WARN slow

        """).log)
        await log.hideLines(alsoIn: other.entries, named: "old.log")
        await log.waitForFilter()
        XCTAssertTrue(log.isFiltering)
        XCTAssertEqual(log.visibleEntries.map(\.id), [4])
        let added = LogEntry.entries(from: NDJSONParser().parse(Data("20:00:05 INFO ready\n20:00:06 WARN new\n".utf8), firstLine: 5))
        log.replaceEntries(from: 5, with: added)
        XCTAssertEqual(log.visibleEntries.map(\.id), [4, 6])
        await log.showInFullLog(4)
        XCTAssertNil(log.baseline)
        XCTAssertEqual(log.visibleEntries.count, 6)
        log.returnToFilter()
        await log.waitForFilter()
        XCTAssertEqual(log.baseline?.name, "old.log")
        XCTAssertEqual(log.visibleEntries.map(\.id), [4, 6])
        log.clearFilter()
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.count, 6)
    }

    func testHidesLinesAndShowsThemAgain() async throws {
        let model = DocumentModel(text: text)
        let log = try XCTUnwrap(model.log)
        log.hide(try XCTUnwrap(log.linePattern(of: 3)))
        await log.waitForFilter()
        XCTAssertTrue(log.isFiltering)
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 4])
        log.replaceRecords(
            from: 5,
            with: NDJSONParser().parse(Data("20:00:05 ERROR order 333 failed\n\tat Api.run\n20:00:06 WARN slow".utf8), firstLine: 5)
        )
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 4, 7])
        log.replaceRecords(from: 6, with: NDJSONParser().parse(Data("\tat Other.run\n20:00:07 WARN slow".utf8), firstLine: 6))
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 4, 7])
        XCTAssertEqual(log.linePattern(of: 6)?.text, log.linePattern(of: 5)?.text)
        log.hide(try XCTUnwrap(log.linePattern(of: 7)))
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 4])
        log.selection = 1
        await log.showInFullLog(1)
        XCTAssertEqual(log.visibleEntries.count, 7)
        log.returnToFilter()
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 4])
        log.showAgain(try XCTUnwrap(log.linePattern(of: 7)))
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 4, 7])
        log.clearFilter()
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.count, 7)
    }
}
