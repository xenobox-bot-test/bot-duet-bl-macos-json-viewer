import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class RecentSearchesTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let name = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    func testKeepsTheNewestSearchesFirst() throws {
        let defaults = try makeDefaults()
        let searches = RecentSearches(key: "searches", defaults: defaults)
        ["timeout", " $..id ", "a", "", "timeout", String(repeating: "x", count: 501)].forEach(searches.add)
        XCTAssertEqual(searches.texts, ["timeout", "$..id"])
        XCTAssertEqual(RecentSearches(key: "searches", defaults: defaults).texts, ["timeout", "$..id"])
        XCTAssertEqual(RecentSearches(key: "others", defaults: defaults).texts, [])
        searches.add("timeout after")
        XCTAssertEqual(searches.texts, ["timeout after", "$..id"])
        (1...12).forEach { searches.add("order \($0)0") }
        XCTAssertEqual(searches.texts.count, RecentSearches.limit)
        XCTAssertEqual(searches.texts.first, "order 120")
        searches.clear()
        XCTAssertEqual(RecentSearches(key: "searches", defaults: defaults).texts, [])
    }

    func testMenuSearchesAgain() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let searches = RecentSearches(key: "searches", defaults: try makeDefaults())
        ["first", "second"].forEach(searches.add)
        var chosen: [String] = []
        let menu = NSHostingMenu(rootView: RecentSearchItems(searches: searches) { chosen.append($0) })
        menu.update()
        XCTAssertEqual(menu.items.map(\.title), ["second", "first", "", "Clear Recent Searches"])
        guard menu.items.count == 4 else { return }
        menu.performActionForItem(at: 1)
        XCTAssertEqual(chosen, ["first"])
        menu.performActionForItem(at: 3)
        XCTAssertEqual(searches.texts, [])
    }

    func testRemembersWhatStaysInTheField() async throws {
        let searches = RecentSearches(key: "searches", defaults: try makeDefaults())
        let field = TextField("Search", text: .constant("timeout")).remembersSearches(in: searches, text: .constant("timeout"))
        let broken = TextField("Search", text: .constant("$[")).remembersSearches(in: searches, text: .constant("$["), isValid: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VStack { field; broken })
        window.orderFrontRegardless()
        defer { window.close() }
        for _ in 0..<80 where searches.texts.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(searches.texts, ["timeout"])
    }
}
