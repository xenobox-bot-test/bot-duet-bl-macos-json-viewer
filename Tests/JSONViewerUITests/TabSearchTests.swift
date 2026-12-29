import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class TabSearchTests: XCTestCase {
    private func openTabs() -> DocumentTabs {
        let tabs = DocumentTabs()
        tabs.selected.text = "{\n  \"name\": \"alpha\",\n  \"note\": \"none\"\n}"
        tabs.add().text = "{\n  \"id\": 1\n}"
        tabs.add().text = "한글 ALPHA\nbeta alpha\n"
        return tabs
    }

    func testFindsInEveryTab() async throws {
        let tabs = openTabs()
        tabs.search.query = "alpha"
        tabs.search.search(in: tabs)
        await tabs.search.waitForSearch()
        XCTAssertFalse(tabs.search.isSearching)
        XCTAssertEqual(tabs.search.found.map(\.source), [tabs.tabs[0], tabs.tabs[2]].map {
            TabSearch.Found.Source.tab(ObjectIdentifier($0), contentID: $0.rawText.contentID)
        })
        XCTAssertEqual(tabs.search.found.map { $0.matches.map(\.line) }, [[2], [1, 2]])
        tabs.search.query = ""
        tabs.search.search(in: tabs)
        await tabs.search.waitForSearch()
        XCTAssertTrue(tabs.search.found.isEmpty)
    }

    func testFindsInTheFilesOfTheFolder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let logs = folder.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"name":"alpha"}"#.utf8).write(to: folder.appendingPathComponent("open.json"))
        try Data(#"{"name":"beta"}"#.utf8).write(to: folder.appendingPathComponent("other.json"))
        try Data("20:00:01 INFO 시작\n20:00:02 ERROR 주문 alpha\n".utf8).write(to: logs.appendingPathComponent("server.log"))
        let tabs = DocumentTabs()
        await tabs.open([folder, folder.appendingPathComponent("open.json")])
        tabs.search.isShown = true
        tabs.search.query = "ALPHA"
        tabs.search.search(in: tabs)
        await tabs.search.waitForSearch()
        XCTAssertEqual(tabs.search.found.map(\.title), ["open.json", "logs/server.log"])
        XCTAssertFalse(tabs.search.isCut)
        let found = try XCTUnwrap(tabs.search.found.last)
        XCTAssertEqual(found.matches.map(\.line), [2])
        await tabs.search.show(found.matches[0], of: found, in: tabs)
        XCTAssertFalse(tabs.search.isShown)
        XCTAssertEqual(tabs.tabs.count, 2)
        XCTAssertEqual(tabs.selected.title, "server.log")
        XCTAssertEqual(tabs.selected.mode, .raw)
        let range = try XCTUnwrap(tabs.selected.rawText.requestedRange)
        XCTAssertEqual((tabs.selected.text as NSString).substring(with: NSRange(range)), "alpha")
    }

    func testShowsAFoundPlaceInRaw() async throws {
        let tabs = openTabs()
        let text = tabs.selected.text
        tabs.search.isShown = true
        tabs.search.query = "/^beta/"
        tabs.search.search(in: tabs)
        await tabs.search.waitForSearch()
        let found = try XCTUnwrap(tabs.search.found.first)
        tabs.select(tabs.tabs[0])
        await tabs.search.show(found.matches[0], of: found, in: tabs)
        XCTAssertFalse(tabs.search.isShown)
        XCTAssertTrue(tabs.selected === tabs.tabs[2])
        XCTAssertEqual(tabs.selected.mode, .raw)
        let range = try XCTUnwrap(tabs.selected.rawText.requestedRange)
        XCTAssertEqual((text as NSString).substring(with: NSRange(range)), "beta")
    }

    func testSearchesAgainWhenTheTextHasChanged() async throws {
        let tabs = openTabs()
        tabs.search.isShown = true
        tabs.search.query = "beta"
        tabs.search.search(in: tabs)
        await tabs.search.waitForSearch()
        let found = try XCTUnwrap(tabs.search.found.first)
        tabs.selected.text = "nothing here"
        tabs.select(tabs.tabs[0])
        await tabs.search.show(found.matches[0], of: found, in: tabs)
        await tabs.search.waitForSearch()
        XCTAssertTrue(tabs.search.isShown)
        XCTAssertTrue(tabs.search.found.isEmpty)
        XCTAssertTrue(tabs.selected === tabs.tabs[0])
    }

    func testSelectsAnotherPlaceWhileRawIsShown() async throws {
        let model = DocumentModel(text: "one\ntwo\nthree")
        model.mode = .raw
        await model.waitForParse()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(model: model))
        window.orderFront(nil)
        defer { window.close() }
        for (range, text) in [(4..<7, "two"), (8..<13, "three")] {
            model.rawText.request(range)
            EventPump.run(for: 5) { self.selectedText(in: window.contentView) == text }
            XCTAssertEqual(selectedText(in: window.contentView), text)
        }
    }

    func testListsWhatWasFound() async throws {
        let tabs = openTabs()
        tabs.search.query = "alpha"
        tabs.search.search(in: tabs)
        await tabs.search.waitForSearch()
        XCTAssertEqual(tabs.search.found.map { TabSearchView.heading(of: $0) }, ["Untitled (1)", "Untitled (2)"])
        let view = NSHostingView(rootView: TabSearchView(search: tabs.search, tabs: tabs))
        XCTAssertEqual(view.fittingSize, NSSize(width: 600, height: 420))
    }

    private func selectedText(in view: NSView?) -> String? {
        guard let view else { return nil }
        if let textView = view as? NSTextView, !textView.isFieldEditor, textView.selectedRange().length > 0 {
            return (textView.string as NSString).substring(with: textView.selectedRange())
        }
        return view.subviews.lazy.compactMap { self.selectedText(in: $0) }.first
    }
}
