import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerCore
@testable import JSONViewerUI

@MainActor
final class DiffTableTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
    }

    private func temporaryFile(_ name: String, _ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func descendant<T: NSView>(_ type: T.Type, of view: NSView?) -> T? {
        if let match = view as? T { return match }
        return view?.subviews.lazy.compactMap { self.descendant(type, of: $0) }.first
    }

    private func showTable(_ model: DocumentModel) throws -> NSTableView {
        NSApplication.shared.setActivationPolicy(.regular)
        let size = NSSize(width: 760, height: 360)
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

    private func rows(_ table: NSTableView) -> [[String]] {
        (0..<table.numberOfRows).map { row in
            (0..<table.numberOfColumns).map { column in
                let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView
                return cell?.textField?.stringValue ?? ""
            }
        }
    }

    private func comparedModel() async throws -> DocumentModel {
        let model = DocumentModel(text: #"{"name":"old","port":80,"gone":[1]}"#)
        await model.compare(with: try temporaryFile("new.json", #"{"name":"new","port":80,"added":true}"#))
        return model
    }

    func testListsAndFiltersChanges() async throws {
        let model = try await comparedModel()
        let table = try showTable(model)
        XCTAssertEqual(rows(table), [
            ["± Changed", "$.name", "\"old\"", "\"new\""],
            ["− Removed", "$.gone", "[1]", ""],
            ["+ Added", "$.added", "", "true"]
        ])
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        let comparison = try XCTUnwrap(model.comparison)
        comparison.setHidden(true, .removed)
        await comparison.waitForFilter()
        EventPump.run(for: 0.2)
        XCTAssertEqual(rows(table).map { $0[1] }, ["$.name", "$.added"])
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertEqual(comparison.diff.count(of: .removed), 1)
        comparison.setHidden(false, .removed)
        await comparison.waitForFilter()
        EventPump.run(for: 0.2)
        XCTAssertEqual(table.numberOfRows, 3)
    }

    func testHighlightsTheChangedPartOfText() async throws {
        let model = DocumentModel(text: #"{"url":"https://example.com/v1/users","name":"old"}"#)
        await model.compare(withPasted: #"{"url":"https://example.com/v2/users","name":"new"}"#)
        let table = try showTable(model)
        XCTAssertEqual(rows(table)[0][2...], ["\"https://example.com/v1/users\"", "\"https://example.com/v2/users\""])
        let marked = (0..<2).map { row in
            (2..<4).map { column -> String in
                let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView
                guard let text = cell?.textField?.attributedStringValue else { return "" }
                var found = ""
                text.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: text.length)) { color, range, _ in
                    if color != nil { found += (text.string as NSString).substring(with: range) }
                }
                return found
            }
        }
        XCTAssertEqual(marked, [["1", "2"], ["", ""]])
    }

    func testFindsAndCopiesChanges() async throws {
        let model = try await comparedModel()
        let table = try showTable(model)
        let comparison = try XCTUnwrap(model.comparison)
        let everything = await comparison.changesText()
        XCTAssertEqual(everything, "~ $.name: \"old\" → \"new\"\n- $.gone: [1]\n+ $.added: true\n")
        let patch = await model.patchText()
        let operations = try JSONParser().parse(try XCTUnwrap(patch))
        XCTAssertEqual(operations.childCount, 3)
        XCTAssertEqual(operations[1]?["path"], .string("/gone"))
        comparison.filterText = "NEW"
        await comparison.waitForFilter()
        EventPump.run(for: 0.2)
        XCTAssertEqual(rows(table).map { $0[1] }, ["$.name"])
        let found = await comparison.changesText()
        XCTAssertEqual(found, "~ $.name: \"old\" → \"new\"\n")
        let markdown = await comparison.changesMarkdown()
        XCTAssertTrue(markdown.hasSuffix("\n| changed | `$.name` | `\"old\"` | `\"new\"` |\n"))
        comparison.setHidden(true, .changed)
        await comparison.waitForFilter()
        EventPump.run(for: 0.2)
        XCTAssertEqual(table.numberOfRows, 0)
    }

    func testIgnoresAKeyEverywhere() async throws {
        let model = DocumentModel(text: #"{"at":1,"items":[{"id":1,"at":2,"meta":{"at":{"a":1}}}],"count":1}"#)
        let other = #"{"at":5,"items":[{"id":1,"at":6,"meta":{"at":{"a":2}}}],"count":2}"#
        await model.compare(withPasted: other)
        let comparison = try XCTUnwrap(model.comparison)
        XCTAssertEqual(comparison.visibleChanges.map(\.key), ["at", "at", "a", "count"])
        comparison.ignoredKeys = ["at"]
        await comparison.waitForFilter()
        XCTAssertEqual(comparison.visibleChanges.map(\.location.description), ["$.count"])
        let table = try showTable(model)
        XCTAssertEqual(rows(table).map { $0[1] }, ["$.count"])
        await model.compare(withPasted: other)
        let next = try XCTUnwrap(model.comparison)
        XCTAssertFalse(next === comparison)
        await next.waitForFilter()
        XCTAssertEqual(next.visibleChanges.count, 1)
        next.ignoredKeys = []
        await next.waitForFilter()
        XCTAssertEqual(next.visibleChanges.count, 4)
    }

    func testKeepsFilterWhenTheDocumentIsEdited() async throws {
        let model = try await comparedModel()
        let comparison = try XCTUnwrap(model.comparison)
        comparison.setHidden(true, .changed)
        model.text = #"{"name":"other","port":81}"#
        await model.waitForParse()
        await comparison.waitForFilter()
        XCTAssertTrue(model.comparison === comparison)
        XCTAssertEqual(comparison.visibleChanges.map(\.location.description), ["$.added"])
        XCTAssertEqual(comparison.diff.count(of: .changed), 2)
    }

    func testRightClickCopiesFromChange() async throws {
        try XCTSkipUnless(CGPreflightPostEventAccess(), "This Mac does not allow tests to post mouse events")
        let model = try await comparedModel()
        let table = try showTable(model)
        let menu = try XCTUnwrap(table.menu)
        let area = table.rect(ofRow: 1)
        let place = table.convert(NSPoint(x: area.minX + 200, y: area.midY), to: nil)
        let screenPlace = try XCTUnwrap(window).convertPoint(toScreen: place)
        RightClick(at: try EventPump.screenPoint(screenPlace)).start()
        EventPump.run(for: 4) { !menu.items.isEmpty }
        EventPump.run(for: 1)
        XCTAssertEqual(menu.items.map(\.title), ["Copy Path", "Copy Before", "", "Use This Change", "", "Ignore the Key gone Everywhere", "", "Show in Tree"])
        guard menu.items.count == 8 else { return }
        menu.performActionForItem(at: 0)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "$.gone")
        menu.performActionForItem(at: 1)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "[\n  1\n]")
        menu.performActionForItem(at: 5)
        XCTAssertEqual(model.comparison?.ignoredKeys, ["gone"])
        menu.performActionForItem(at: 7)
        XCTAssertEqual(model.mode, .tree)
        XCTAssertEqual(model.tree?.selectedLocation?.description, "$.gone")
    }

    private func useEveryChange(of text: String, from other: String, matchesByID: Bool = false) async throws -> String {
        let model = DocumentModel(text: text)
        await model.compare(withPasted: other)
        model.matchComparedItemsByID(matchesByID)
        await model.waitForParse()
        for _ in 0..<20 {
            guard let change = model.comparison?.diff.changes.first else { break }
            await model.use([change], undoManager: nil)
            await model.waitForParse()
        }
        XCTAssertEqual(model.comparison?.diff.changes, [])
        return model.text
    }

    func testUsesChangesOneByOne() async throws {
        let text = """
        {
          "name": "old",
          "ports": [
            80,
            90
          ],
          "gone": true,
          "empty": []
        }

        """
        let other = #"{"name":"new","ports":[70,80,{"tls":[443]}],"empty":[1],"added":{"a":[]}}"#
        let used = try await useEveryChange(of: text, from: other)
        XCTAssertEqual(used, """
        {
          "name": "new",
          "ports": [
            70,
            80,
            {
              "tls": [
                443
              ]
            }
          ],
          "empty": [1],
          "added": {
            "a": []
          }
        }

        """)
        let compact = try await useEveryChange(of: #"{"list":[{"id":1,"a":1},{"id":2}]}"#, from: other)
        XCTAssertEqual(try JSONParser().parse(compact), try JSONParser().parse(other))
        XCTAssertFalse(compact.contains("\n"))
        let matched = try await useEveryChange(
            of: #"[{"id":1,"a":1},{"id":2,"a":2}]"#,
            from: #"[{"id":3},{"id":2,"a":5}]"#,
            matchesByID: true
        )
        XCTAssertEqual(matched, #"[{"id":3},{"id":2,"a":5}]"#)
    }

    func testUndoesAUsedChange() async throws {
        let model = try await comparedModel()
        let original = model.text
        let undoManager = UndoManager()
        let change = try XCTUnwrap(model.comparison?.diff.changes.first)
        await model.use([change], undoManager: undoManager)
        XCTAssertEqual(model.text, #"{"name":"new","port":80,"gone":[1]}"#)
        await model.waitForParse()
        await model.use([change], undoManager: undoManager)
        XCTAssertEqual(model.text, #"{"name":"new","port":80,"gone":[1]}"#)
        undoManager.undo()
        XCTAssertEqual(model.text, original)
    }

    func testUsesAllShownChangesAtOnce() async throws {
        let model = DocumentModel(text: #"{"port":80,"list":[1,2,3],"gone":true}"#)
        let original = model.text
        await model.compare(withPasted: #"{"port":81,"list":[0,1,3,4],"new":null}"#)
        let comparison = try XCTUnwrap(model.comparison)
        let undoManager = UndoManager()
        comparison.filterText = "list"
        await comparison.waitForFilter()
        await model.use(comparison.visibleChanges, undoManager: undoManager)
        XCTAssertEqual(model.text, #"{"port":80,"list":[0,1,3,4],"gone":true}"#)
        await model.waitForParse()
        await model.comparison?.waitForFilter()
        XCTAssertEqual(model.comparison?.diff.changes.map(\.location.description), ["$.port", "$.gone", "$.new"])
        XCTAssertEqual(model.comparison?.visibleChanges, [])
        undoManager.undo()
        XCTAssertEqual(model.text, original)
        await model.waitForParse()
        await model.use(try XCTUnwrap(model.comparison).diff.changes, undoManager: undoManager)
        XCTAssertEqual(model.text, #"{"port":81,"list":[0,1,3,4],"new":null}"#)
        XCTAssertNil(model.fileError)
    }

    func testShowsMovedItemInTree() async throws {
        let model = DocumentModel(text: #"{"list":[{"id":1,"a":1},{"id":2,"a":2}]}"#)
        await model.compare(withPasted: #"{"list":[{"id":2,"a":3},{"id":1,"a":1},{"id":0}]}"#)
        model.matchComparedItemsByID(true)
        await model.waitForParse()
        let changes = try XCTUnwrap(model.comparison?.diff.changes)
        XCTAssertEqual(changes.map(\.location.description), ["$.list[0].a", "$.list[2]"])
        XCTAssertNil(changes[1].leftLocation)
        model.showInTree(at: try XCTUnwrap(changes[0].leftLocation))
        XCTAssertEqual(model.mode, .tree)
        XCTAssertEqual(model.tree?.selectedLocation?.description, "$.list[1].a")
    }

    func testOpensAnEmptyListForEqualDocuments() async throws {
        let model = DocumentModel(text: "[1]")
        await model.compare(with: try temporaryFile("same.json", "[ 1.0 ]"))
        XCTAssertEqual(model.comparison?.diff.changes.isEmpty, true)
    }
}
