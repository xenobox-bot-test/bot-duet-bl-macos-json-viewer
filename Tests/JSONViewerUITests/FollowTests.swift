import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class FollowTests: XCTestCase {
    private func logFile(_ text: String, suffix: String = ".log") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)\(suffix)")
        try Data(text.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func wait(until isDone: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !isDone(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(isDone())
    }

    func testShowsNewLinesThroughActiveFilter() async throws {
        let url = try logFile("ERROR first\nINFO second\n")
        let model = DocumentModel()
        await model.open(url)
        let log = try XCTUnwrap(model.log)
        log.toggle(.error)
        await log.waitForFilter()
        log.selection = 1
        model.startFollowing(interval: .milliseconds(20))
        XCTAssertTrue(model.isFollowing)
        try append("INFO third\nERROR fourth\n", to: url)
        try await wait { log.entries.count == 4 }
        XCTAssertEqual(log.visibleEntries.map(\.id), [1, 4])
        XCTAssertEqual(log.levelCounts, [.error: 2, .info: 2])
        XCTAssertEqual(log.selection, 1)
        XCTAssertEqual(model.text, "ERROR first\nINFO second\nINFO third\nERROR fourth\n")
        XCTAssertTrue(model.log === log)
        model.stopFollowing()
        XCTAssertFalse(model.isFollowing)
    }

    func testFollowsPlainTextWithStackTraces() async throws {
        for suffix in [".txt", ".log.1", ""] {
            let url = try logFile("20:00:01 INFO ready\n20:00:02 ERROR failed\n", suffix: suffix)
            let model = DocumentModel()
            await model.open(url)
            let log = try XCTUnwrap(model.log, suffix)
            log.toggle(.error)
            await log.waitForFilter()
            model.startFollowing(interval: .milliseconds(20))
            try append("Traceback:\n", to: url)
            try await wait { log.entries.count == 3 }
            try append("  File app.py\n20:00:03 INFO again\n", to: url)
            try await wait { log.entries.count == 5 }
            XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3, 4])
            XCTAssertEqual(log.levelCounts, [.error: 1, .info: 2])
            XCTAssertEqual(log.entries.last?.timestamp, "20:00:03")
            model.stopFollowing()
        }
    }

    func testFollowsMergedLogs() async throws {
        let api = try logFile("20:00:01 INFO api one\n20:00:04 INFO api two\n")
        let worker = try logFile("20:00:02 INFO worker one\n")
        let model = DocumentModel()
        await model.open(api)
        await model.merge(with: worker)
        let log = try XCTUnwrap(model.log)
        log.toggleMark(of: 2)
        log.toggleMark(of: 3)
        log.setNote("look here", for: 3)
        log.selection = 3
        XCTAssertTrue(model.canFollow)
        model.startFollowing(interval: .milliseconds(20))
        try append("20:00:03 ERROR worker two\n  at Job.run\n", to: worker)
        try await wait { log.entries.count == 5 }
        XCTAssertEqual(log.entries.map(\.source), [0, 1, 1, 1, 0])
        XCTAssertEqual(log.entries.map(\.id), Array(1...5))
        XCTAssertEqual(log.levelCounts, [.info: 3, .error: 1])
        try append("20:00:05 INFO api three\n", to: api)
        try await wait { log.entries.count == 6 }
        XCTAssertEqual(
            model.text,
            "20:00:01 INFO api one\n20:00:02 INFO worker one\n20:00:03 ERROR worker two\n  at Job.run\n"
                + "20:00:04 INFO api two\n20:00:05 INFO api three\n"
        )
        XCTAssertEqual(log.marks, [2, 5])
        XCTAssertEqual(log.markNotes, [5: "look here"])
        XCTAssertEqual(log.selection, 5)
        XCTAssertTrue(model.log === log)
        XCTAssertEqual(log.sourceNames, [api.lastPathComponent, worker.lastPathComponent])
        model.stopFollowing()
        XCTAssertNil(model.fileError)
    }

    func testWaitsForALineToAppear() async throws {
        let url = try logFile("INFO deploy finished\nINFO dep")
        let model = DocumentModel()
        var alerts = 0
        model.onAwaitedLine = { alerts += 1 }
        await model.open(url)
        let log = try XCTUnwrap(model.log)
        log.keyword = " "
        log.awaitKeyword()
        XCTAssertNil(log.awaited)
        log.keyword = "Deploy finished "
        log.awaitKeyword()
        XCTAssertEqual(log.keyword, "")
        model.startFollowing(interval: .milliseconds(20))
        try append("loy started\nINFO two\n", to: url)
        try await wait { log.entries.count == 3 }
        XCTAssertNotNil(log.awaited)
        XCTAssertNil(log.awaited?.foundLine)
        XCTAssertEqual(alerts, 0)
        try append("INFO three\nINFO deploy finished\n", to: url)
        try await wait { log.entries.count == 5 }
        XCTAssertEqual(log.awaited?.foundLine, 5)
        try append("INFO deploy finished\n", to: url)
        try await wait { log.entries.count == 6 }
        XCTAssertEqual(log.awaited?.foundLine, 5)
        XCTAssertEqual(alerts, 1)
        model.stopFollowing()
        log.keyword = "deploy finished"
        log.awaitKeyword()
        try append("INFO three deploy finished\n", to: url)
        model.startFollowing(interval: .milliseconds(20))
        try await wait { alerts == 2 }
        XCTAssertEqual(log.awaited?.foundLine, 7)
        log.keyword = "deploy finished"
        log.awaitKeyword()
        try "INFO deploy finished\n".write(to: url, atomically: false, encoding: .utf8)
        try await wait { alerts == 3 }
        XCTAssertEqual(log.awaited?.foundLine, 1)
        model.stopFollowing()
    }

    func testCountsErrorsNobodyHasSeen() async throws {
        let api = try logFile("INFO api\n")
        let worker = try logFile("ERROR old\n")
        let tabs = DocumentTabs()
        var isAppActive = true
        tabs.isAppActive = { isAppActive }
        await tabs.open([api, worker])
        let models = tabs.tabs
        for model in models { model.startFollowing(interval: .milliseconds(20)) }
        try append("ERROR one\n  at Api.run\nINFO two\nFATAL three\n", to: api)
        try await wait { models[0].unseenErrors == 2 }
        XCTAssertEqual(models[1].unseenErrors, 0)
        XCTAssertEqual(tabs.unseenErrors, 2)
        DockBadge.show(tabs.unseenErrors, for: tabs)
        XCTAssertEqual(DockBadge.label, "2")
        tabs.select(models[0])
        XCTAssertEqual(tabs.unseenErrors, 0)
        DockBadge.show(tabs.unseenErrors, for: tabs)
        XCTAssertNil(DockBadge.label)
        try append("ERROR four\n", to: api)
        try await wait { models[0].log?.entries.count == 6 }
        XCTAssertEqual(tabs.unseenErrors, 0)
        isAppActive = false
        try append("ERROR five\n", to: api)
        try await wait { models[0].log?.entries.count == 7 }
        XCTAssertEqual(tabs.unseenErrors, 1)
        models[0].markErrorsSeen()
        XCTAssertEqual(tabs.unseenErrors, 0)
        for model in models { model.stopFollowing() }
    }

    func testFollowsLogThatStartsEmpty() async throws {
        let url = try logFile("")
        let model = DocumentModel()
        await model.open(url)
        XCTAssertTrue(model.canFollow)
        model.startFollowing(interval: .milliseconds(20))
        try append("20:00:01 WARN first\n", to: url)
        try await wait { model.log?.entries.count == 1 }
        XCTAssertEqual(model.log?.levelCounts, [.warning: 1])
        model.stopFollowing()
    }

    func testStartsOverWhenFileIsCleared() async throws {
        let url = try logFile("INFO one\nINFO two\n")
        let model = DocumentModel()
        await model.open(url)
        model.startFollowing(interval: .milliseconds(20))
        try await Task.sleep(for: .milliseconds(100))
        try Data("WARN new\n".utf8).write(to: url)
        try await wait { model.text == "WARN new\n" }
        XCTAssertEqual(model.log?.levelCounts, [.warning: 1])
        model.stopFollowing()
    }

    func testStopsWhenTextIsEditedOrFileDisappears() async throws {
        let url = try logFile("INFO one\n")
        let model = DocumentModel()
        XCTAssertFalse(model.canFollow)
        model.startFollowing()
        XCTAssertFalse(model.isFollowing)
        await model.open(url)
        model.startFollowing(interval: .milliseconds(20))
        model.text += "INFO typed\n"
        XCTAssertFalse(model.isFollowing)
        await model.waitForParse()
        XCTAssertFalse(model.canFollow)
        await model.open(url)
        XCTAssertTrue(model.canFollow)
        model.startFollowing(interval: .milliseconds(20))
        try FileManager.default.removeItem(at: url)
        try await wait { !model.isFollowing }
        XCTAssertNotNil(model.fileError)
    }

    func testKeepsFilterThatIsStillRunning() async throws {
        let log = LogModel(entries: [])
        let source = try XCTUnwrap(DocumentModel(text: "{\"level\":\"info\"}\n{\"level\":\"error\"}\n{\"level\":\"error\"}").log)
        log.replaceEntries(from: 1, with: Array(source.entries.prefix(2)))
        log.toggle(.error)
        log.replaceEntries(from: 3, with: Array(source.entries.suffix(1)))
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2, 3])
    }

    func testStopsWhenModelIsReleased() async throws {
        let url = try logFile("INFO one\n")
        weak var released: DocumentModel?
        do {
            let model = DocumentModel()
            await model.open(url)
            model.startFollowing(interval: .milliseconds(20))
            released = model
            XCTAssertTrue(model.isFollowing)
        }
        try await wait { released == nil }
    }

    private func update(_ url: URL, _ follower: inout LogFollower, adding text: String) throws -> LogUpdate {
        try append(text, to: url)
        return try XCTUnwrap(follower.readChanges())
    }

    func testAppendsToFormattedTextWhileItIsBeingPrepared() async throws {
        let url = try logFile("{\"a\":1}\n{\"b\":")
        let model = DocumentModel()
        await model.open(url)
        var follower = LogFollower(url: url)
        _ = try follower.readChanges()
        model.mode = .formatted
        model.show(try update(url, &follower, adding: "2}\n{\"c\":3}\n"))
        await model.waitForParse()
        let expected = "{\n  \"a\": 1\n}\n{\n  \"b\": 2\n}\n{\n  \"c\": 3\n}"
        XCTAssertEqual(model.formattedText, expected)
        model.show(try update(url, &follower, adding: "plain\n"))
        XCTAssertEqual(model.formattedText, expected + "\nplain")
        model.mode = .tree
        model.show(try update(url, &follower, adding: "more\n"))
        XCTAssertEqual(model.formattedText, expected + "\nplain")
        model.mode = .formatted
        await model.waitForParse()
        XCTAssertEqual(model.formattedText, expected + "\nplain\nmore")
    }

    func testRawViewKeepsItsPlaceWhileLinesArrive() async throws {
        let url = try logFile((0..<400).map { "INFO line \($0)\n" }.joined())
        let model = DocumentModel()
        await model.open(url)
        model.mode = .raw
        var follower = LogFollower(url: url)
        _ = try follower.readChanges()
        let window = showWindow(model)
        defer { window.close() }
        let textView = try XCTUnwrap(textView(in: window.contentView))
        textView.scroll(NSPoint(x: 0, y: 1_500))
        settle(window)
        let place = textView.visibleRect.origin.y
        XCTAssertGreaterThan(place, 1_000)
        model.show(try update(url, &follower, adding: "INFO 새 줄\n"))
        settle(window)
        XCTAssertEqual(textView.string, model.text)
        XCTAssertEqual(textView.visibleRect.origin.y, place, accuracy: 1)
        textView.scrollToEndOfDocument(nil)
        settle(window)
        model.show(try update(url, &follower, adding: (0..<50).map { "WARN \($0)\n" }.joined()))
        settle(window)
        XCTAssertEqual(textView.string, model.text)
        XCTAssertEqual(textView.visibleRect.maxY, textView.bounds.maxY, accuracy: 60)
    }

    func testTableShowsNewRowsAndKeepsSelection() async throws {
        let url = try logFile((0..<200).map { "INFO line \($0)\n" }.joined() + "WARN unfinished")
        let model = DocumentModel()
        await model.open(url)
        let log = try XCTUnwrap(model.log)
        var follower = LogFollower(url: url)
        _ = try follower.readChanges()
        let window = showWindow(model)
        defer { window.close() }
        let table = try XCTUnwrap(tableView(in: window.contentView))
        XCTAssertEqual(table.numberOfRows, 201)
        table.selectRowIndexes(IndexSet(integer: 5), byExtendingSelection: false)
        XCTAssertEqual(log.selection, 6)
        table.scrollRowToVisible(200)
        settle(window)
        XCTAssertEqual(message(in: table, row: 200), "WARN unfinished")
        model.show(try update(url, &follower, adding: " no more\nERROR last\n"))
        settle(window)
        XCTAssertEqual(table.numberOfRows, 202)
        XCTAssertEqual(message(in: table, row: 200), "WARN unfinished no more")
        XCTAssertEqual(message(in: table, row: 201), "ERROR last")
        XCTAssertEqual(table.selectedRow, 5)
        log.toggle(.error)
        await log.waitForFilter()
        settle(window)
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertNil(log.selection)
    }

    private func message(in table: NSTableView, row: Int) -> String? {
        (table.view(atColumn: 3, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue
    }

    private func tableView(in view: NSView?) -> NSTableView? {
        if let tableView = view as? NSTableView { return tableView }
        return view?.subviews.lazy.compactMap { self.tableView(in: $0) }.first
    }

    private func textView(in view: NSView?) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        return view?.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    private func showWindow(_ model: DocumentModel) -> NSWindow {
        _ = NSApplication.shared
        let size = NSSize(width: 700, height: 400)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: ContentView(model: model).frame(width: size.width, height: size.height)
        )
        window.orderFrontRegardless()
        settle(window)
        return window
    }

    private func settle(_ window: NSWindow) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.layoutIfNeeded()
        window.displayIfNeeded()
    }
}
