import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class LogNavigationTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
    }

    private func makeLog(_ lines: [String]) throws -> (DocumentModel, LogModel) {
        let model = DocumentModel(text: lines.joined(separator: "\n") + "\n")
        return (model, try XCTUnwrap(model.log))
    }

    func testGoesToLineOrTime() async throws {
        let (_, log) = try makeLog([
            "2026-12-24 20:00:01 INFO ready", "\tat Api.run", "2026-12-24 20:00:05 ERROR one", "2026-12-25 09:30:00 INFO two"
        ])
        var problem = await log.go(to: "3")
        XCTAssertNil(problem)
        XCTAssertEqual(log.selection, 3)
        for (text, line) in [("20:00:02", 3), ("2026-12-25", 4), (" 1,000 ", 4), ("20:00", 1), ("09:00", 4), ("23:00", 4), ("2", 2)] {
            problem = await log.go(to: text)
            XCTAssertNil(problem, text)
            XCTAssertEqual(log.selection, line, text)
        }
        for text in ["2026-12-26 10:00", "soon", "0", ""] {
            problem = await log.go(to: text)
            XCTAssertNotNil(problem, text)
            XCTAssertEqual(log.selection, 2, text)
        }
        log.keyword = "INFO"
        await log.waitForFilter()
        problem = await log.go(to: "20:00:02")
        XCTAssertNil(problem)
        XCTAssertEqual(log.selection, 4)
        problem = await log.go(to: "1")
        XCTAssertNil(problem)
        problem = await log.go(to: "3")
        XCTAssertNil(problem)
        XCTAssertEqual(log.selection, 4)
    }

    func testGoesToTheLineOfAPlaceInTheOverview() async throws {
        let lines = (1...600).map { "20:00:01 \($0 == 301 ? "ERROR" : "INFO") line \($0)" }
        let (_, log) = try makeLog(lines)
        let overview = await log.overview()
        XCTAssertEqual(overview.places.map(\.kind), [.error])
        log.showLine(at: 0.505, of: overview)
        XCTAssertEqual(log.selection, 301)
        log.showLine(at: 0.9, of: overview)
        XCTAssertEqual(log.selection, 541)
        log.keyword = "ERROR"
        await log.waitForFilter()
        let filtered = await log.overview()
        XCTAssertEqual(filtered.rowCount, 1)
        log.selection = nil
        log.showLine(at: 0.9, of: overview)
        XCTAssertNil(log.selection)
    }

    func testMovesBetweenErrorsAndWrapsAround() async throws {
        let (_, log) = try makeLog([
            "20:00:01 INFO ready", "20:00:02 ERROR one", "\tat Api.run", "20:00:03 WARN slow", "20:00:04 FATAL two"
        ])
        XCTAssertTrue(log.hasErrors)
        var lines: [Int?] = []
        for _ in 0..<3 {
            log.goToNext(.error)
            lines.append(log.selection)
        }
        XCTAssertEqual(lines, [2, 5, 2])
        log.goToPrevious(.error)
        XCTAssertEqual(log.selection, 5)
        log.selection = 4
        log.goToPrevious(.error)
        XCTAssertEqual(log.selection, 2)
        log.selection = nil
        log.goToPrevious(.error)
        XCTAssertEqual(log.selection, 5)
        log.keyword = "one"
        await log.waitForFilter()
        log.goToNext(.error)
        XCTAssertEqual(log.selection, 2)
    }

    func testShowsALineInTheFullLogAndReturns() async throws {
        let (_, log) = try makeLog([
            "20:00:01 INFO ready", "20:00:02 ERROR one", "20:00:03 INFO retry", "20:00:04 ERROR two"
        ])
        await log.showInFullLog(2)
        XCTAssertNil(log.selection)
        XCTAssertNil(log.filterToReturnTo)
        log.toggle(.error)
        log.startTime = "20:00:03"
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [4])
        await log.showInFullLog(4)
        XCTAssertEqual(log.visibleEntries.count, 4)
        XCTAssertEqual(log.selection, 4)
        XCTAssertFalse(log.isFiltering)
        XCTAssertNotNil(log.filterToReturnTo)
        log.returnToFilter()
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [4])
        XCTAssertEqual(log.startTime, "20:00:03")
        XCTAssertNil(log.filterToReturnTo)
        await log.showInFullLog(4)
        log.keyword = "retry"
        XCTAssertNil(log.filterToReturnTo)
    }

    func testFollowsAnIdentifierAndReturns() async throws {
        let (_, log) = try makeLog([
            "20:00:01 INFO start requestId=req-88f1", "20:00:02 ERROR lost requestId=req-90aa",
            "20:00:03 ERROR failed requestId=req-88f1", "20:00:04 INFO done"
        ])
        log.toggle(.error)
        await log.waitForFilter()
        XCTAssertEqual(log.identifiers(of: 3).map(\.value), ["req-88f1"])
        XCTAssertEqual(log.identifiers(of: 4), [])
        await log.showLines(with: "req-88f1", from: 3)
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 3])
        XCTAssertEqual(log.selection, 3)
        XCTAssertEqual(log.filterToReturnTo?.isFiltering, true)
        await log.showLines(with: "req-90aa", from: 2)
        XCTAssertEqual(log.visibleEntries.map(\.id), [2])
        log.returnToFilter()
        await log.waitForFilter()
        XCTAssertNil(log.followedIdentifier)
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
        await log.showLines(with: "req-88f1", from: 3)
        log.keyword = "lost"
        XCTAssertNil(log.filterToReturnTo)
        XCTAssertNil(log.followedIdentifier)
    }

    func testStaysWithoutErrorsOrMarks() throws {
        let (_, log) = try makeLog(["20:00:01 INFO ready", "20:00:02 INFO done"])
        XCTAssertFalse(log.hasErrors)
        log.goToNext(.error)
        log.goToPrevious(.mark)
        XCTAssertNil(log.selection)
    }

    func testMovesBetweenMarks() throws {
        let (_, log) = try makeLog((1...6).map { "20:00:0\($0) INFO line \($0)" })
        for line in [2, 5] {
            log.selection = line
            log.toggleMarkOfSelection()
        }
        log.goToNext(.mark)
        XCTAssertEqual(log.selection, 2)
        log.goToNext(.mark)
        XCTAssertEqual(log.selection, 5)
        log.toggleMarkOfSelection()
        XCTAssertEqual(log.marks, [2])
        log.removeAllMarks()
        XCTAssertTrue(log.marks.isEmpty)
    }

    func testKeepsMarksOfLinesThatStay() throws {
        let (_, log) = try makeLog((1...4).map { "20:00:0\($0) INFO line \($0)" })
        for line in [2, 4] { log.toggleMark(of: line) }
        let added = LogEntry.entries(from: NDJSONParser().parse(Data("20:00:04 INFO line 4 again".utf8), firstLine: 4))
        log.replaceEntries(from: 4, with: added)
        XCTAssertEqual(log.marks, [2, 4])
        let replaced = LogEntry.entries(from: NDJSONParser().parse(Data("20:01:00 INFO new file\n20:01:01 INFO b".utf8)))
        log.replaceEntries(from: 1, with: replaced)
        XCTAssertTrue(log.marks.isEmpty)
    }

    private func table(in view: NSView?) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view?.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    func testShowsMarksAndScrollsToErrors() throws {
        let (model, log) = try makeLog((1...500).map { "20:00:01 \($0 == 400 ? "ERROR" : "INFO") line \($0)" })
        _ = NSApplication.shared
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
        window.orderFrontRegardless()
        EventPump.run(for: 0.4)
        let table = try XCTUnwrap(table(in: window.contentView))
        XCTAssertFalse(table.rows(in: table.visibleRect).contains(399))
        log.goToNext(.error)
        log.toggleMarkOfSelection()
        EventPump.run(for: 0.4)
        let rows = table.rows(in: table.visibleRect)
        XCTAssertTrue(rows.contains(399))
        XCTAssertGreaterThan(399 - rows.location, 1)
        XCTAssertGreaterThan(NSMaxRange(rows) - 399, 2)
        XCTAssertEqual(table.selectedRow, 399)
        let line = table.view(atColumn: 0, row: 399, makeIfNecessary: true) as? NSTableCellView
        XCTAssertEqual(line?.textField?.stringValue, "★ 400")
    }
}
