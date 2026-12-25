import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class SavedFiltersTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "SavedFiltersTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    private func makeLog(_ text: String? = nil) throws -> LogModel {
        try XCTUnwrap(DocumentModel(text: text ?? """
        {"level":"info","msg":"ready","status":200}
        {"level":"error","msg":"payment timeout","status":504}
        {"level":"error","msg":"payment refused","status":402}
        """).log)
    }

    private func filter(_ name: String, keyword: String = "timeout") -> SavedFilter {
        SavedFilter(name: name, levels: [.fatal, .error], keyword: keyword, conditionText: "@.status >= 500")
    }

    func testRemembersFilters() throws {
        let defaults = try makeDefaults()
        let savedFilters = SavedFilters(defaults: defaults)
        savedFilters.save(filter("Payments"))
        savedFilters.save(filter("Search", keyword: "slow"))
        savedFilters.save(filter("Payments", keyword: "refused"))
        XCTAssertEqual(savedFilters.filters.map(\.name), ["Payments", "Search"])
        let restored = SavedFilters(defaults: defaults).filters
        XCTAssertEqual(restored, savedFilters.filters)
        XCTAssertEqual(restored.first?.keyword, "refused")
        XCTAssertEqual(restored.first?.levels, [.error, .fatal])
        savedFilters.remove(filter("Payments"))
        XCTAssertEqual(SavedFilters(defaults: defaults).filters.map(\.name), ["Search"])
    }

    func testStartsEmptyWhenStoredDataIsUnreadable() throws {
        let defaults = try makeDefaults()
        defaults.set(Data("broken".utf8), forKey: "savedFilters")
        let savedFilters = SavedFilters(defaults: defaults)
        XCTAssertTrue(savedFilters.filters.isEmpty)
        savedFilters.save(filter("Payments"))
        XCTAssertEqual(SavedFilters(defaults: defaults).filters.count, 1)
    }

    func testAppliesSavedFilterToAnotherLog() async throws {
        let first = try makeLog()
        XCTAssertFalse(first.canSaveFilter)
        first.levels = [.error]
        first.conditionText = "@.status >= 500"
        XCTAssertTrue(first.canSaveFilter)
        let saved = first.filterToSave(named: "  Server errors ")
        XCTAssertEqual(saved.name, "Server errors")
        let second = try makeLog()
        second.keyword = "refused"
        second.startTime = "10:05"
        second.apply(saved)
        XCTAssertTrue(second.isApplying(saved))
        XCTAssertEqual(second.startTime, "10:05")
        second.startTime = ""
        await second.waitForFilter()
        XCTAssertEqual(second.visibleEntries.map(\.id), [2])
        second.clearFilter()
        await second.waitForFilter()
        XCTAssertEqual(second.visibleEntries.count, 3)
    }

    func testReplacesConditionThatHadAnError() async throws {
        let log = try makeLog()
        log.conditionText = "@.status >"
        XCTAssertNotNil(log.conditionError)
        XCTAssertFalse(log.canSaveFilter)
        log.apply(filter("Payments"))
        XCTAssertNil(log.conditionError)
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [2])
    }

    func testSuggestsAName() throws {
        let log = try makeLog()
        XCTAssertEqual(log.suggestedFilterName, "")
        log.levels = [.fatal, .error]
        log.keyword = " timeout "
        log.conditionText = "@.status >= 500"
        XCTAssertEqual(log.suggestedFilterName, "Error, Fatal · timeout · @.status >= 500")
        XCTAssertEqual(log.filterToSave(named: " ").name, log.suggestedFilterName)
        XCTAssertEqual(log.filterToSave(named: " ").keyword, " timeout ")
    }

    func testMenuAppliesAndDeletes() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let savedFilters = SavedFilters(defaults: try makeDefaults())
        savedFilters.save(filter("Payments"))
        savedFilters.save(filter("Search", keyword: "slow"))
        let log = try makeLog()
        var saves = 0
        let menu = NSHostingMenu(rootView: SavedFilterItems(log: log, savedFilters: savedFilters) { saves += 1 })
        menu.update()
        XCTAssertEqual(menu.items.map(\.title), ["Payments", "Search", "", "Save Current Filter…", "Delete"])
        guard menu.items.count == 5 else { return }
        XCTAssertFalse(menu.items[3].isEnabled)
        menu.performActionForItem(at: 0)
        XCTAssertTrue(log.isApplying(filter("Payments")))
        menu.update()
        XCTAssertEqual(menu.items.prefix(2).map(\.state), [.on, .off])
        XCTAssertTrue(menu.items[3].isEnabled)
        menu.performActionForItem(at: 3)
        XCTAssertEqual(saves, 1)
        menu.performActionForItem(at: 0)
        XCTAssertFalse(log.canSaveFilter)
        let deletion = try XCTUnwrap(menu.items[4].submenu)
        deletion.update()
        XCTAssertEqual(deletion.items.map(\.title), ["Payments", "Search"])
        guard deletion.items.count == 2 else { return }
        deletion.performActionForItem(at: 0)
        XCTAssertEqual(savedFilters.filters.map(\.name), ["Search"])
    }
}
