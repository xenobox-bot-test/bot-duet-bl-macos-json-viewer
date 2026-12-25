import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class LogTimelineTests: XCTestCase {
    private let text = (0..<10).map { "20:00:0\($0) \($0 == 3 ? "ERROR" : "INFO") line \($0)\n" }.joined()

    private func makeLog() async throws -> LogModel {
        let log = try XCTUnwrap(DocumentModel(text: text).log)
        XCTAssertNil(log.timeline)
        log.showsTimeline = true
        await log.waitForSummaries()
        return log
    }

    private func lines(_ log: LogModel) -> [Int]? {
        log.timeline?.bars.map(\.lines)
    }

    func testFollowsFilterAndLimitsTime() async throws {
        let log = try await makeLog()
        XCTAssertEqual(lines(log), Array(repeating: 1, count: 10))
        log.limitTime(to: 2...4, of: try XCTUnwrap(log.timeline))
        XCTAssertEqual([log.startTime, log.endTime], ["20:00:02", "20:00:04"])
        XCTAssertTrue(log.hasTimeLimit)
        await log.waitForFilter()
        await log.waitForSummaries()
        XCTAssertEqual(log.visibleEntries.map(\.id), [3, 4, 5])
        XCTAssertEqual(lines(log), [1, 1, 1])
        XCTAssertEqual(log.timeline?.bars.map(\.errors), [0, 1, 0])
        log.clearTimes()
        XCTAssertFalse(log.hasTimeLimit)
        await log.waitForFilter()
        await log.waitForSummaries()
        XCTAssertEqual(lines(log)?.count, 10)
        log.levels = [.fatal]
        await log.waitForFilter()
        await log.waitForSummaries()
        XCTAssertNil(log.timeline)
        log.showsTimeline = false
        log.levels = []
        await log.waitForFilter()
        await log.waitForSummaries()
        XCTAssertNil(log.timeline)
    }

    func testAddsFollowedLines() async throws {
        let log = try await makeLog()
        let added = Data("20:00:09 WARN line 9\n20:00:11 INFO line 10".utf8)
        log.replaceEntries(from: 10, with: LogEntry.entries(from: NDJSONParser().parse(added, firstLine: 10)))
        XCTAssertEqual(lines(log), Array(repeating: 1, count: 10) + [0, 1])
        XCTAssertEqual(log.timeline?.bars[9].warnings, 1)
        log.replaceEntries(from: 1, with: LogEntry.entries(from: NDJSONParser().parse("21:00:00 INFO new")))
        await log.waitForSummaries()
        XCTAssertEqual(lines(log), [1])
        XCTAssertEqual(log.timeline?.times(of: 0...0).start, "21:00:00")
    }

    func testStaysOpenForTheNextLog() async throws {
        let model = DocumentModel(text: text)
        model.log?.showsTimeline = true
        model.text = "21:00:00 INFO next\n21:00:01 INFO last\n"
        await model.waitForParse()
        let log = try XCTUnwrap(model.log)
        XCTAssertEqual(log.entries.count, 2)
        XCTAssertTrue(log.showsTimeline)
        await log.waitForSummaries()
        XCTAssertEqual(lines(log), [1, 1])
    }

    func testFindsBarUnderPointer() {
        let places = [(-5.0, 0), (0, 0), (99, 0), (100, 1), (399, 3), (400, 3), (900, 3)]
        for (x, expected) in places {
            XCTAssertEqual(LogTimelineView.bar(at: x, width: 400, count: 4), expected, "\(x)")
        }
        XCTAssertEqual(LogTimelineView.bar(at: 10, width: 0, count: 4), 0)
    }

    func testDraggingAcrossBarsLimitsTime() async throws {
        try XCTSkipUnless(CGPreflightPostEventAccess(), "This Mac does not allow tests to post mouse events")
        let log = try await makeLog()
        NSApplication.shared.setActivationPolicy(.regular)
        let size = NSSize(width: 616, height: 90)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 300, y: 300), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: LogTimelineView(log: log).frame(width: size.width, height: size.height, alignment: .top)
        )
        defer { window.close() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        EventPump.run(for: 0.5)
        let places = try [155.0, 275.0].map { x in
            try EventPump.screenPoint(window.convertPoint(toScreen: NSPoint(x: 8 + x, y: size.height - 28)))
        }
        for _ in 0..<2 where !log.hasTimeLimit {
            MouseDrag(from: places[0], to: places[1]).start()
            EventPump.run(for: 4) { log.hasTimeLimit }
        }
        XCTAssertEqual([log.startTime, log.endTime], ["20:00:02", "20:00:04"])
    }
}
