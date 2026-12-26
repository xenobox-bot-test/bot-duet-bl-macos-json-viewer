import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class LogTableTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
    }

    private func descendant<T: NSView>(_ type: T.Type, of view: NSView?) -> T? {
        if let match = view as? T { return match }
        return view?.subviews.lazy.compactMap { self.descendant(type, of: $0) }.first
    }

    private func showTable(_ model: DocumentModel) throws -> NSTableView {
        NSApplication.shared.setActivationPolicy(.regular)
        let size = NSSize(width: 760, height: 420)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 300, y: 200), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: ContentView(model: model).frame(width: size.width, height: size.height)
        )
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
        EventPump.run(for: 0.4)
        return try XCTUnwrap(descendant(NSTableView.self, of: window.contentView))
    }

    func testCopiesEverySelectedLineAndKeepsOneAfterFiltering() async throws {
        let model = DocumentModel(text: "10:00:01 INFO one\n10:00:02 ERROR two\n10:00:03 INFO three\n10:00:04 ERROR four\n")
        let log = try XCTUnwrap(model.log)
        let table = try showTable(model)
        table.selectRowIndexes([0, 1], byExtendingSelection: false)
        table.selectRowIndexes([3], byExtendingSelection: true)
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.selectedRowIndexes, [0, 1, 3])
        XCTAssertEqual(log.selection, 4)
        XCTAssertEqual(log.selectedLinesText, "3 lines selected, 3.00 s from first to last")
        XCTAssertTrue(NSApp.sendAction(#selector(NSText.copy(_:)), to: table, from: nil))
        XCTAssertEqual(
            NSPasteboard.general.string(forType: .string),
            "10:00:01 INFO one\n10:00:02 ERROR two\n10:00:04 ERROR four"
        )
        log.toggle(.error)
        await log.waitForFilter()
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(table.selectedRowIndexes, [1])
        XCTAssertEqual(log.selection, 4)
        XCTAssertNil(log.selectedLinesText)
    }

    func testFiltersByValueOfTheSelectedLine() async throws {
        let model = DocumentModel(text: """
        {"level":"info","msg":"one","request":{"id":"r1","tags":["a"]}}
        {"level":"info","msg":"two","request":{"id":"r2","tags":["b"]}}
        {"level":"error","msg":"three","request":{"id":"r1","tags":["a","b"]}}
        """)
        let log = try XCTUnwrap(model.log)
        let table = try showTable(model)
        table.selectRowIndexes([2], byExtendingSelection: false)
        EventPump.run(for: 0.3)
        func tables(in view: NSView?) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view?.subviews.flatMap(tables(in:)) ?? []
        }
        let detail = try XCTUnwrap(tables(in: window?.contentView).first { $0.delegate is TreeTableView.Coordinator })
        let coordinator = try XCTUnwrap(detail.delegate as? TreeTableView.Coordinator)
        XCTAssertNotNil(coordinator.onFilter)
        let tree = try XCTUnwrap(log.tree)
        XCTAssertNil(tree.condition(at: [2], isEqual: true))
        coordinator.onFilter?(try XCTUnwrap(tree.condition(at: [2, 0], isEqual: true)))
        XCTAssertEqual(log.conditionText, "@.request.id == 'r1'")
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 3])
        coordinator.onFilter?(try XCTUnwrap(tree.condition(at: [2, 1, 1], isEqual: false)))
        await log.waitForFilter()
        XCTAssertEqual(log.conditionText, "@.request.id == 'r1' && @.request.tags[1] != 'b'")
        XCTAssertEqual(log.visibleEntries.map(\.id), [1])
    }

    func testTintsWarningsAndErrors() async throws {
        let model = DocumentModel(text: "10:00:01 INFO one\n10:00:02 ERROR two\n10:00:03 WARN three\n10:00:04 INFO four\n")
        let log = try XCTUnwrap(model.log)
        let table = try showTable(model)
        func color(_ row: Int) -> NSColor? {
            table.rowView(atRow: row, makeIfNecessary: true)?.backgroundColor
        }
        XCTAssertEqual(color(1), NSColor.systemRed.withAlphaComponent(0.1))
        XCTAssertEqual(color(2), NSColor.systemOrange.withAlphaComponent(0.1))
        XCTAssertEqual(color(0), .controlBackgroundColor)
        log.keyword = "INFO"
        await log.waitForFilter()
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(color(1), .controlBackgroundColor)
    }

    func testCopiesManyLinesWithoutBlocking() async throws {
        let lines = (0..<20_000).map { "10:00:01 INFO line \($0)" }
        let table = try showTable(DocumentModel(text: lines.joined(separator: "\n")))
        NSPasteboard.general.clearContents()
        table.selectAll(nil)
        let coordinator = try XCTUnwrap(table.delegate as? LogTableView.Coordinator)
        coordinator.copySelectedLines()
        await coordinator.copyTask?.value
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), lines.joined(separator: "\n"))
    }

    private func cells(_ table: NSTableView) -> [[String]] {
        (0..<table.numberOfRows).map { row in
            (0..<table.numberOfColumns).map { column in
                let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView
                return cell?.textField?.stringValue ?? ""
            }
        }
    }

    func testShowsFieldsAsColumns() async throws {
        let model = DocumentModel(text: """
        {"level":"info","msg":"one","http":{"status":200,"path":"/a"}}
        {"level":"error","msg":"two","http":{"status":504}}
        """)
        let log = try XCTUnwrap(model.log)
        let table = try showTable(model)
        XCTAssertEqual(log.columnChoices.map(\.name), ["http.status", "http.path"])
        for field in log.fields.reversed() { log.setColumn(field, isShown: true) }
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.tableColumns.map(\.title), ["Line", "Level", "Time", "http.path", "http.status", "Message"])
        XCTAssertEqual(cells(table), [["1", "INFO", "", "/a", "200", "one"], ["2", "ERROR", "", "", "504", "two"]])
        log.setColumn(log.fields[1], isShown: false)
        log.toggle(.error)
        await log.waitForFilter()
        EventPump.run(for: 0.3)
        XCTAssertEqual(cells(table), [["2", "ERROR", "", "504", "two"]])
        log.hideAllColumns()
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.numberOfColumns, 4)
    }

    func testShowsTimeSincePreviousLine() async throws {
        let model = DocumentModel(text: "10:00:01 INFO one\n10:00:01.250 WARN two\n10:00:04 INFO three\n")
        let log = try XCTUnwrap(model.log)
        let table = try showTable(model)
        XCTAssertTrue(log.hasTimes)
        log.showsGaps = true
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.tableColumns.map(\.title), ["Line", "Level", "Time", "Gap", "Message"])
        XCTAssertEqual(cells(table).map { $0[3] }, ["", "+250 ms", "+2.75 s"])
        log.keyword = "INFO"
        await log.waitForFilter()
        EventPump.run(for: 0.3)
        XCTAssertEqual(cells(table).map { $0[3] }, ["", "+3.00 s"])
        log.hideAllColumns()
        EventPump.run(for: 0.3)
        XCTAssertEqual(table.numberOfColumns, 4)
    }

    func testShowsTimesInAnotherTimeZone() async throws {
        let model = DocumentModel(text: """
        {"time":"2026-12-25T15:30:00.250Z","level":"info","msg":"one"}
        {"time":"2026-12-25T18:30:01+03:00","level":"info","msg":"two"}
        {"time":"soon","level":"info","msg":"three"}
        """)
        let log = try XCTUnwrap(model.log)
        log.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let table = try showTable(model)
        XCTAssertTrue(log.hasTimeZones)
        let original = ["2026-12-25T15:30:00.250Z", "2026-12-25T18:30:01+03:00", "soon"]
        XCTAssertEqual(cells(table).map { $0[2] }, original)
        log.showsLocalTimes = true
        EventPump.run(for: 0.3)
        XCTAssertEqual(cells(table).map { $0[2] }, ["2026-12-26 00:30:00.250", "2026-12-26 00:30:01", "soon"])
        log.showsLocalTimes = false
        EventPump.run(for: 0.3)
        XCTAssertEqual(cells(table).map { $0[2] }, original)
        let plain = DocumentModel(text: "20:00:01 INFO one\n20:00:02 INFO two\n")
        XCTAssertEqual(plain.log?.hasTimeZones, false)
    }

    func testRightClickLimitsTheTimeRange() async throws {
        try XCTSkipUnless(CGPreflightPostEventAccess(), "This Mac does not allow tests to post mouse events")
        let model = DocumentModel(text: """
        2026-12-24 20:00:01,120 INFO  [main] ready
        2026-12-24 20:00:02,004 ERROR [worker-1] payment failed
        java.lang.IllegalStateException: timeout
        2026-12-24 20:00:03,310 WARN  [worker-2] slow query
        """)
        let log = try XCTUnwrap(model.log)
        let table = try showTable(model)
        let menu = try XCTUnwrap(table.menu)
        let area = table.rect(ofRow: 2)
        let place = table.convert(NSPoint(x: area.minX + 200, y: area.midY), to: nil)
        let screenPlace = try XCTUnwrap(window).convertPoint(toScreen: place)
        RightClick(at: try EventPump.screenPoint(screenPlace)).start()
        EventPump.run(for: 4) { !menu.items.isEmpty }
        EventPump.run(for: 1)
        XCTAssertEqual(menu.items.map(\.title), [
            "Copy Line", "Mark Line", "Hide Lines Like This", "", "Show From This Time", "Show Until This Time"
        ])
        guard menu.items.count == 6 else { return }
        menu.performActionForItem(at: 0)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "java.lang.IllegalStateException: timeout")
        menu.performActionForItem(at: 4)
        XCTAssertEqual(log.startTime, "2026-12-24 20:00:02,004")
        await log.waitForFilter()
        EventPump.run(for: 0.2)
        XCTAssertEqual(table.numberOfRows, 3)
        menu.performActionForItem(at: 5)
        XCTAssertEqual(log.endTime, "2026-12-24 20:00:02,004")
        await log.waitForFilter()
        EventPump.run(for: 0.2)
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
    }
}
