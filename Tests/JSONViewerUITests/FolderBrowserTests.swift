import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class FolderBrowserTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, to path: String, daysAgo: Double = 0) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        let date = Date(timeIntervalSinceNow: -daysAgo * 86_400)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    func testListsTheFilesItCanOpen() throws {
        for path in [
            "b.json", "a10.log", "a2.log", "app.log.2.gz", "notes.txt", "Makefile", "photo.png", ".hidden.json",
            "logs/old/server.log", "node_modules/x/package.json", "Tool.app/Contents/Info.plist", "Cargo.lock"
        ] {
            try write("{}", to: path)
        }
        let listing = try FolderListing(folder)
        XCTAssertEqual(
            listing.files.map(\.path),
            ["a2.log", "a10.log", "app.log.2.gz", "b.json", "Cargo.lock", "logs/old/server.log", "notes.txt"]
        )
        XCTAssertFalse(listing.isCut)
        XCTAssertEqual(listing.files.first?.size, 2)
        XCTAssertNil(listing.files.first?.folder)
        XCTAssertEqual(listing.files.first { $0.name == "server.log" }?.folder, "logs/old")
        let cut = try FolderListing(folder, fileLimit: 3)
        XCTAssertEqual(cut.files.count, 3)
        XCTAssertTrue(cut.isCut)
        XCTAssertThrowsError(try FolderListing(folder.appendingPathComponent("missing")))
    }

    func testOpensFilesOfTheFolderInTabs() async throws {
        try write(#"{"id":1}"#, to: "one.json", daysAgo: 2)
        try write(#"{"id":2}"#, to: "in/two.json", daysAgo: 1)
        let tabs = DocumentTabs()
        await tabs.openDropped([folder])
        XCTAssertEqual(tabs.folder.url, folder)
        XCTAssertTrue(tabs.selected.isBlank)
        await tabs.folder.waitForListing()
        XCTAssertEqual(tabs.folder.files.map(\.path), ["in/two.json", "one.json"])
        tabs.folder.filter = "ONE"
        XCTAssertEqual(tabs.folder.files.map(\.path), ["one.json"])
        for file in tabs.folder.files { await tabs.open(file.url) }
        tabs.folder.filter = ""
        try write(#"{"id":3}"#, to: "three.json")
        tabs.folder.read()
        await tabs.folder.waitForListing()
        tabs.folder.showsNewestFirst = true
        XCTAssertEqual(tabs.folder.files.map(\.name), ["three.json", "two.json", "one.json"])
        await tabs.open(try XCTUnwrap(tabs.folder.files.first).url)
        await tabs.selected.waitForParse()
        XCTAssertEqual(tabs.tabs.map { tabs.title(of: $0) }, ["one.json", "three.json"])
        XCTAssertEqual(tabs.selected.jsonValue?["id"]?.scalarText, "3")
        tabs.folder.close()
        XCTAssertNil(tabs.folder.url)
        XCTAssertTrue(tabs.folder.files.isEmpty)
    }

    func testComparesWithAnotherFolder() async throws {
        try write(#"{"a":1,"b":2}"#, to: "here/same.json")
        try write("{\n  \"b\": 2,\n  \"a\": 1\n}\n", to: "there/same.json")
        try write(#"{"host":"dev","port":80,"v":1}"#, to: "here/in/config.json")
        try write(#"{"host":"prod","port":443,"v":1}"#, to: "there/in/config.json")
        try write("INFO one\n", to: "here/run.log")
        try write("INFO two\n", to: "there/run.log")
        try write("{}", to: "here/old.json")
        try write("{}", to: "there/new.json")
        let tabs = DocumentTabs()
        await tabs.open(folder.appendingPathComponent("here"))
        await tabs.folder.waitForListing()
        let browser = tabs.folder
        browser.compare(with: folder.appendingPathComponent("there"))
        await browser.waitForListing()
        XCTAssertEqual(browser.comparison?.states, [
            "same.json": .same, "in/config.json": .changed(count: 2), "run.log": .changed(count: nil),
            "old.json": .onlyHere, "new.json": .onlyThere
        ])
        XCTAssertEqual(browser.files.map(\.path), ["in/config.json", "new.json", "old.json", "run.log"])
        await browser.openFile(try XCTUnwrap(browser.files.first), in: tabs)
        XCTAssertEqual(tabs.selected.mode, .diff)
        XCTAssertEqual(tabs.selected.comparison?.visibleChanges.map(\.location.description), ["$.host", "$.port"])
        browser.showsOnlyDifferences = false
        XCTAssertEqual(browser.files.count, 5)
        try write(#"{"host":"prod","port":443,"v":1}"#, to: "here/in/config.json")
        browser.read()
        await browser.waitForListing()
        XCTAssertEqual(browser.comparison?.states["in/config.json"], .same)
        browser.stopComparing()
        await browser.waitForListing()
        XCTAssertNil(browser.comparison)
        XCTAssertEqual(browser.files.map(\.path), ["in/config.json", "old.json", "run.log", "same.json"])
    }

    func testTellsWhenTheFolderCannotBeRead() async {
        let browser = FolderBrowser()
        browser.open(folder.appendingPathComponent("missing"))
        await browser.waitForListing()
        XCTAssertNotNil(browser.problem)
        XCTAssertFalse(browser.isReading)
    }

    func testShowsTheFolderBesideTheDocument() async throws {
        try write(#"{"id":1}"#, to: "one.json")
        let tabs = DocumentTabs()
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 120, width: 640, height: 420),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: DocumentTabsView(tabs: tabs).modifier(SmallestWindowSize(tabs: tabs)))
        window.orderFrontRegardless()
        EventPump.run(for: 0.3)
        let content = try XCTUnwrap(window.contentView)
        XCTAssertEqual(content.frame.width, 640, accuracy: 1)
        await tabs.open(folder)
        await tabs.folder.waitForListing()
        EventPump.run(for: 0.5)
        print("[measured] window with a folder is \(content.frame.width) points wide")
        XCTAssertGreaterThanOrEqual(content.frame.width, 640 + FolderSidebar.width)
        let screen = try XCTUnwrap(window.screen).visibleFrame
        XCTAssertLessThanOrEqual(window.frame.maxX, max(screen.maxX, window.frame.width))
    }
}
