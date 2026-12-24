import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class RecentFilesTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "RecentFilesTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    private func temporaryFile(_ name: String, _ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func file(_ path: String) -> URL {
        URL(fileURLWithPath: path)
    }

    func testKeepsTheNewestFilesFirstWithoutRepeats() throws {
        let defaults = try makeDefaults()
        let recentFiles = RecentFiles(defaults: defaults)
        for index in 0..<12 { recentFiles.add(file("/logs/\(index).log")) }
        recentFiles.add(file("/logs/other/../5.log"))
        XCTAssertEqual(recentFiles.urls.map(\.lastPathComponent), [5, 11, 10, 9, 8, 7, 6, 4, 3, 2].map { "\($0).log" })
        XCTAssertEqual(RecentFiles(defaults: defaults).urls.map(\.path), recentFiles.urls.map(\.path))
        recentFiles.clear()
        XCTAssertTrue(RecentFiles(defaults: defaults).urls.isEmpty)
    }

    func testShowsTheFolderOnlyForEqualNames() throws {
        let recentFiles = RecentFiles(defaults: try makeDefaults())
        let urls = ["/a/server.log", "/b/server.log", "/a/orders.json"].map(file)
        urls.forEach(recentFiles.add)
        XCTAssertEqual(urls.map(recentFiles.title(for:)), ["server.log — /a", "server.log — /b", "orders.json"])
    }

    func testRemembersOnlyFilesThatOpened() async throws {
        let recentFiles = RecentFiles(defaults: try makeDefaults())
        let model = DocumentModel(recentFiles: recentFiles)
        let first = try temporaryFile("first.json", "[1]")
        let second = try temporaryFile("second.log", "20:00:01 INFO ready\n")
        await model.open(first)
        await model.open(second)
        XCTAssertEqual(recentFiles.urls.map(\.lastPathComponent), ["second.log", "first.json"])
        await model.open(first.deletingLastPathComponent().appendingPathComponent("missing.json"))
        XCTAssertNotNil(model.fileError)
        XCTAssertEqual(recentFiles.urls.count, 2)
        try FileManager.default.removeItem(at: first)
        await model.open(first)
        XCTAssertEqual(recentFiles.urls.map(\.lastPathComponent), ["second.log"])
        XCTAssertEqual(model.title, "second.log")
    }

    func testMenuOpensAndClears() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let recentFiles = RecentFiles(defaults: try makeDefaults())
        recentFiles.add(file("/logs/old.log"))
        recentFiles.add(file("/logs/new.log"))
        var opened: [String] = []
        let menu = NSHostingMenu(rootView: RecentFileItems(recentFiles: recentFiles) { opened.append($0.path) })
        menu.update()
        XCTAssertEqual(menu.items.map(\.title), ["new.log", "old.log", "", "Clear Menu"])
        guard menu.items.count == 4 else { return }
        menu.performActionForItem(at: 1)
        XCTAssertEqual(opened, ["/logs/old.log"])
        menu.performActionForItem(at: 3)
        XCTAssertTrue(recentFiles.urls.isEmpty)
    }
}
