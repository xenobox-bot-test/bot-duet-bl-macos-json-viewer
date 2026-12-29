import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerCore
@testable import JSONViewerUI

@MainActor
final class DocumentTabsTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
    }

    private func file(_ name: String, _ text: String, in folderName: String = "logs") throws -> URL {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = parent.appendingPathComponent(folderName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: parent) }
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func titles(_ tabs: DocumentTabs) -> [String] {
        tabs.tabs.map { tabs.title(of: $0) }
    }

    func testOpensFilesInTheirOwnTabs() async throws {
        let tabs = DocumentTabs()
        XCTAssertEqual(titles(tabs), ["New Tab"])
        let first = try file("a.json", "[1]")
        let second = try file("b.log", "INFO ready\n")
        await tabs.open([first, second])
        XCTAssertEqual(titles(tabs), ["a.json", "b.log"])
        XCTAssertEqual(tabs.selected.fileURL, second)
        await tabs.open(first)
        XCTAssertEqual(tabs.tabs.count, 2)
        XCTAssertEqual(tabs.selected.fileURL, first)
        try Data("[1,2]".utf8).write(to: first)
        await tabs.open(first)
        XCTAssertEqual(tabs.tabs.count, 2)
        XCTAssertEqual(tabs.selected.text, "[1,2]")
    }

    func testTabMenuMovesComparesAndCloses() async throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tabs = DocumentTabs()
        await tabs.open([try file("a.json", "[1]"), try file("b.json", "[2]"), try file("c.json", "[3]")])
        let models = tabs.tabs
        func makeMenu(_ model: DocumentModel) -> NSMenu {
            let menu = NSHostingMenu(rootView: TabMenuItems(tabs: tabs, model: model))
            menu.update()
            return menu
        }
        func press(_ title: String, of model: DocumentModel) throws {
            let menu = makeMenu(model)
            let index = menu.indexOfItem(withTitle: title)
            XCTAssertTrue(try XCTUnwrap(menu.item(withTitle: title), title).isEnabled, title)
            menu.performActionForItem(at: index)
        }
        XCTAssertEqual(makeMenu(models[0]).items.map(\.title), [
            "Compare With This Tab", "", "Show in Finder", "Copy File Path", "",
            "Move Left", "Move Right", "", "Close Tab", "Close Other Tabs", "Close Tabs to the Right"
        ])
        XCTAssertEqual(makeMenu(models[2]).items.first?.title, "Show in Finder")
        XCTAssertEqual(makeMenu(models[0]).item(withTitle: "Move Left")?.isEnabled, false)
        try press("Move Right", of: models[0])
        XCTAssertEqual(titles(tabs), ["b.json", "a.json", "c.json"])
        try press("Move Left", of: models[2])
        XCTAssertEqual(titles(tabs), ["b.json", "c.json", "a.json"])
        XCTAssertTrue(tabs.selected === models[2])
        try press("Copy File Path", of: models[0])
        XCTAssertEqual(Clipboard.text(), models[0].fileURL?.path)
        models[1].text = "[2,2]"
        await models[1].waitForParse()
        try press("Close Tabs to the Right", of: models[2])
        XCTAssertEqual(titles(tabs), ["b.json", "c.json"])
        XCTAssertEqual(makeMenu(models[2]).item(withTitle: "Close Other Tabs")?.isEnabled, false)
        XCTAssertEqual(makeMenu(models[2]).item(withTitle: "Close Tabs to the Right")?.isEnabled, false)
        try press("Close Other Tabs", of: models[1])
        XCTAssertEqual(tabs.tabs.count, 1)
        XCTAssertTrue(tabs.selected === models[1])
    }

    func testOpensPartOfADocumentInANewTab() async throws {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        tabs.selected.text = "{\"user\":{\"id\":1}}"
        await tabs.selected.waitForParse()
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 120, width: 760, height: 420),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DocumentTabsView(tabs: tabs).frame(width: 760, height: 420))
        self.window = window
        window.orderFrontRegardless()
        EventPump.run(for: 0.4)
        func table(in view: NSView?) -> NSTableView? {
            (view as? NSTableView) ?? view?.subviews.lazy.compactMap { table(in: $0) }.first
        }
        let tree = try XCTUnwrap(table(in: window.contentView)?.delegate as? TreeTableView.Coordinator)
        let text = try XCTUnwrap(tabs.selected.tree?.valueText(at: [0]))
        tree.openText?(text)
        XCTAssertEqual(tabs.tabs.count, 2)
        XCTAssertEqual(tabs.selected.text, "{\n  \"id\": 1\n}")
    }

    func testComparesTwoLines() async throws {
        let tabs = DocumentTabs()
        tabs.selected.text = "{\"id\":1,\"ms\":30}\n{\"id\":2,\"ms\":30}\n"
        await tabs.selected.waitForParse()
        let lines = try XCTUnwrap(tabs.selected.log).entries.map(\.record.rawText)
        await tabs.openComparison(of: lines[0], with: lines[1], named: "line 2")
        XCTAssertEqual(tabs.tabs.count, 2)
        XCTAssertEqual(tabs.selected.mode, .diff)
        XCTAssertEqual(tabs.selected.comparison?.title, "line 2")
        XCTAssertEqual(tabs.selected.comparison?.diff.changes.map(\.location.description), ["$.id"])
    }

    func testOpensShownLinesAsATable() async throws {
        let tabs = DocumentTabs()
        tabs.selected.text = """
        {"level":"info","path":"/a","ms":30}
        not json
        {"level":"error","path":"/b","ms":7}
        level=info path="/c" ms=100
        """
        await tabs.selected.waitForParse()
        let log = try XCTUnwrap(tabs.selected.log)
        log.toggle(.info)
        await log.waitForFilter()
        tabs.openText(await log.objectListText(), as: .table)
        XCTAssertEqual(tabs.tabs.count, 2)
        await tabs.selected.waitForParse()
        let table = try XCTUnwrap(tabs.selected.table)
        await table.waitForTable()
        XCTAssertEqual(table.summary, "2 rows, 3 columns")
        table.sort(TableModel.Sorting(column: try XCTUnwrap(table.shownColumns.last), ascending: false))
        await table.waitForTable()
        XCTAssertEqual(table.columnSummary?.numbers.sum, 130)
    }

    func testKeepsPastedTextInItsTab() async throws {
        let tabs = DocumentTabs()
        tabs.selected.text = "[1]"
        await tabs.open(try file("a.json", "[2]"))
        XCTAssertEqual(titles(tabs), ["Untitled", "a.json"])
        XCTAssertEqual(tabs.tabs.first?.text, "[1]")
    }

    func testOpensCopiedText() async throws {
        let tabs = DocumentTabs()
        tabs.openText("[1]")
        XCTAssertEqual(titles(tabs), ["Untitled"])
        tabs.openText("{\"a\":1}")
        XCTAssertEqual(titles(tabs), ["Untitled", "Untitled"])
        await tabs.selected.waitForParse()
        XCTAssertEqual(tabs.selected.jsonValue?.childCount, 1)
        tabs.openText(" \n")
        XCTAssertEqual(tabs.tabs.count, 2)
        XCTAssertEqual(tabs.selected.fileError, "There is no text on the clipboard")
        tabs.selected.dismissFileError()
        tabs.openText(nil)
        XCTAssertEqual(tabs.selected.fileError, "There is no text on the clipboard")
    }

    func testNamesFoldersOfFilesWithTheSameName() async throws {
        let tabs = DocumentTabs()
        await tabs.open([
            try file("server.log", "INFO a\n", in: "api"), try file("server.log", "INFO b\n", in: "web"),
            try file("c.json", "[]")
        ])
        XCTAssertEqual(titles(tabs), ["api/server.log", "web/server.log", "c.json"])
    }

    func testReturnsToTheTabWhenOpeningFails() async throws {
        let tabs = DocumentTabs()
        let first = try file("a.json", "[1]")
        await tabs.open(first)
        await tabs.open(first.deletingLastPathComponent().appendingPathComponent("missing.json"))
        XCTAssertEqual(titles(tabs), ["a.json"])
        XCTAssertEqual(tabs.selected.fileURL, first)
        XCTAssertEqual(tabs.selected.fileError?.hasPrefix("missing.json:"), true)
    }

    func testClosesTabs() async throws {
        let tabs = DocumentTabs()
        await tabs.open([
            try file("a.log", "INFO a\n"), try file("b.log", "INFO b\n"), try file("c.log", "INFO c\n")
        ])
        let models = tabs.tabs
        models[1].startFollowing()
        tabs.select(models[1])
        tabs.close(models[1])
        XCTAssertFalse(models[1].isFollowing)
        XCTAssertTrue(models[1].isBlank)
        XCTAssertTrue(tabs.selected === models[2])
        tabs.close(models[2])
        XCTAssertTrue(tabs.selected === models[0])
        tabs.close(models[0])
        XCTAssertEqual(titles(tabs), ["a.log"])
    }

    func testReopensClosedTabsWithTheirFilters() async throws {
        let tabs = DocumentTabs()
        await tabs.open([try file("a.json", "[{\"a\":1}]"), try file("b.log", "INFO one\nERROR two\n"), try file("c.json", "[]")])
        let (first, second) = (tabs.tabs[0], tabs.tabs[1])
        XCTAssertFalse(tabs.canReopen)
        first.mode = .table
        second.log?.levels = [.error]
        tabs.close(first)
        tabs.close(second)
        XCTAssertEqual(titles(tabs), ["c.json"])
        await tabs.reopenLastClosed()
        XCTAssertEqual(titles(tabs), ["c.json", "b.log"])
        await tabs.selected.log?.waitForFilter()
        XCTAssertEqual(tabs.selected.log?.visibleEntries.map(\.id), [2])
        await tabs.reopenLastClosed()
        XCTAssertEqual(titles(tabs), ["c.json", "b.log", "a.json"])
        XCTAssertEqual(tabs.selected.mode, .table)
        XCTAssertFalse(tabs.canReopen)
    }

    func testReopensFilesOfTheLastSession() async throws {
        let name = "JSONViewerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let files = [try file("a.json", "[1]"), try file("b.json", "[2]"), try file("c.json", "[3]")]
        let first = DocumentTabs(session: TabSession(defaults: defaults))
        await first.open(files)
        first.close(first.tabs[1])
        let session = TabSession(defaults: defaults)
        XCTAssertEqual(session.previousFiles.map(\.lastPathComponent), ["a.json", "c.json"])
        try FileManager.default.removeItem(at: files[2])
        let second = DocumentTabs(session: session)
        await second.reopenPreviousFiles()
        XCTAssertEqual(titles(second), ["a.json"])
        XCTAssertTrue(session.previousFiles.isEmpty)
    }

    func testFollowsThePreferences() async throws {
        let name = "JSONViewerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let files = [try file("a.json", #"{"b":1,"a":2}"#), try file("b.log", "2026-12-24T20:00:01Z INFO one\n")]
        await DocumentTabs(session: TabSession(defaults: defaults)).open(files)
        let preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.formatter, JSONFormatter())
        let first = DocumentTabs(session: TabSession(defaults: defaults), preferences: preferences)
        await first.reopenFilesAtLaunch()
        XCTAssertTrue(first.selected.isBlank)
        preferences.indentation = .tabs
        preferences.sortsKeys = true
        preferences.followsLogs = true
        preferences.showsLocalTimes = true
        preferences.reopensFiles = true
        let saved = Preferences(defaults: defaults)
        let tabs = DocumentTabs(session: TabSession(defaults: defaults), preferences: saved)
        await tabs.reopenFilesAtLaunch()
        XCTAssertEqual(titles(tabs), ["a.json", "b.log"])
        XCTAssertFalse(tabs.tabs[0].isFollowing)
        XCTAssertTrue(tabs.tabs[1].isFollowing)
        XCTAssertEqual(tabs.tabs[1].log?.showsLocalTimes, true)
        for model in tabs.tabs { XCTAssertEqual(model.formatter, JSONFormatter(style: .pretty(indent: "\t"), sortsKeys: true)) }
        tabs.tabs[1].stopFollowing()
        await tabs.reopenFilesAtLaunch()
        XCTAssertEqual(tabs.tabs.count, 2)
    }

    func testMovesBetweenTabs() {
        let tabs = DocumentTabs()
        tabs.add()
        tabs.add()
        tabs.selectNext()
        XCTAssertTrue(tabs.selected === tabs.tabs[0])
        tabs.selectPrevious()
        XCTAssertTrue(tabs.selected === tabs.tabs[2])
        tabs.selectPrevious()
        XCTAssertTrue(tabs.selected === tabs.tabs[1])
    }

    func testDropsCompareInDiffAndOpenElsewhere() async throws {
        let tabs = DocumentTabs()
        let files = [try file("a.json", "[1]"), try file("b.json", "[2]")]
        await tabs.openDropped(files)
        XCTAssertEqual(titles(tabs), ["a.json", "b.json"])
        tabs.selected.mode = .diff
        await tabs.openDropped([files[0]])
        XCTAssertEqual(tabs.tabs.count, 2)
        XCTAssertEqual(tabs.selected.comparison?.diff.changes.count, 1)
    }

    private func table(in view: NSView?) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view?.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    private func show(_ tabs: DocumentTabs) -> NSWindow {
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
            rootView: DocumentTabsView(tabs: tabs).frame(width: size.width, height: size.height)
        )
        self.window = window
        window.orderFrontRegardless()
        EventPump.run(for: 0.4)
        return window
    }

    private func checkPlace(_ name: String, _ text: String) async throws {
        let tabs = DocumentTabs()
        await tabs.open([try file(name, text), try file("other.json", "[1,2,3]")])
        tabs.select(tabs.tabs[0])
        let window = show(tabs)
        let rows = 500
        let firstTable = try XCTUnwrap(table(in: window.contentView))
        XCTAssertGreaterThanOrEqual(firstTable.numberOfRows, rows)
        firstTable.scroll(firstTable.rect(ofRow: 300).origin)
        EventPump.run(for: 0.2)
        let place = firstTable.rows(in: firstTable.visibleRect)
        XCTAssertGreaterThan(place.location, 250)
        tabs.selectNext()
        EventPump.run(for: 0.3)
        XCTAssertLessThan(try XCTUnwrap(table(in: window.contentView)).numberOfRows, 10)
        tabs.selectNext()
        EventPump.run(for: 0.3)
        let secondTable = try XCTUnwrap(table(in: window.contentView))
        XCTAssertFalse(secondTable === firstTable)
        XCTAssertEqual(secondTable.rows(in: secondTable.visibleRect), place)
    }

    func testKeepsPlaceInLog() async throws {
        try await checkPlace("a.log", (1...500).map { "INFO line \($0)\n" }.joined())
    }

    private func textView(in view: NSView?) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        return view?.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    private func firstVisibleLine(of view: NSTextView) throws -> String {
        let index = view.characterIndexForInsertion(at: NSPoint(x: 10, y: view.visibleRect.minY + 5))
        let text = view.string as NSString
        let line = text.lineRange(for: NSRange(location: index, length: 0))
        return text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func checkPlaceInText(mode: ViewMode, lines: Int) async throws {
        let tabs = DocumentTabs()
        let text = "[\n" + (1...lines).map { "\($0)" }.joined(separator: ",\n") + "\n]"
        await tabs.open([try file("a.json", text), try file("other.json", "[1,2,3]")])
        tabs.select(tabs.tabs[0])
        for model in tabs.tabs { model.mode = mode }
        await tabs.selected.waitForParse()
        let window = show(tabs)
        let firstView = try XCTUnwrap(textView(in: window.contentView))
        EventPump.run(for: 5) { firstView.string.hasSuffix("]") }
        firstView.scroll(NSPoint(x: 0, y: 3_000))
        EventPump.run(for: 0.3)
        let place = firstView.visibleRect.minY
        let line = try firstVisibleLine(of: firstView)
        XCTAssertGreaterThan(place, 1_000)
        tabs.selectNext()
        EventPump.run(for: 0.3)
        XCTAssertEqual(try XCTUnwrap(textView(in: window.contentView)).visibleRect.minY, 0, accuracy: 1)
        tabs.selectNext()
        let secondView = { self.textView(in: window.contentView) }
        EventPump.run(for: 5) { (secondView()?.visibleRect.minY ?? 0) > 1_000 }
        EventPump.run(for: 0.3)
        XCTAssertFalse(secondView() === firstView)
        XCTAssertEqual(try firstVisibleLine(of: try XCTUnwrap(secondView())), line, "place \(place)")
    }

    func testKeepsPlaceInText() async throws {
        try await checkPlaceInText(mode: .raw, lines: 1_000)
        try await checkPlaceInText(mode: .formatted, lines: 1_000)
        try await checkPlaceInText(mode: .raw, lines: 60_000)
    }

    func testKeepsPlaceInTree() async throws {
        try await checkPlace("a.json", "[" + (1...500).map(String.init).joined(separator: ",") + "]")
    }
}
