import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerCore
@testable import JSONViewerUI

@MainActor
final class TreeTableTests: XCTestCase {
    private let sample = #"{"a":{"id":"one"},"b":[{"id":"two"},3.50]}"#
    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
    }

    private func descendant<T: NSView>(_ type: T.Type, of view: NSView?) -> T? {
        if let match = view as? T { return match }
        return view?.subviews.lazy.compactMap { self.descendant(type, of: $0) }.first
    }

    private func show(_ model: DocumentModel) {
        _ = NSApplication.shared
        let size = NSSize(width: 600, height: 300)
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
        self.window = window
        settle()
    }

    private func showTable(_ model: DocumentModel) throws -> NSTableView {
        show(model)
        return try XCTUnwrap(descendant(NSTableView.self, of: window?.contentView))
    }

    private func temporaryFile(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try Data(text.utf8).write(to: url)
        return url
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window?.layoutIfNeeded()
    }

    private func texts(_ table: NSTableView) -> [String] {
        (0..<table.numberOfRows).map { row in
            (table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? ""
        }
    }

    private func press(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = [], in table: NSTableView) throws {
        table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: table.window?.windowNumber ?? 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode
        )))
        settle()
    }

    func testShowsTheTimeBesideUnixTimes() throws {
        let model = DocumentModel(text: #"{"id":1766692800,"createdAt":1766692800,"name":"a"}"#)
        let table = try showTable(model)
        let time = try XCTUnwrap(UnixTime.text(of: "1766692800", forKey: "createdAt"))
        XCTAssertEqual(texts(table), ["$ {3}", "id: 1766692800", "createdAt: 1766692800  \(time)", "name: \"a\""])
        XCTAssertEqual(model.tree?.valueText(at: [1]), "1766692800")
    }

    func testExpandsWithButtonAndArrowKeys() throws {
        let model = DocumentModel(text: sample)
        let table = try showTable(model)
        XCTAssertEqual(texts(table), ["$ {2}", "a: {1}", "b: [2]"])
        try XCTUnwrap(descendant(NSButton.self, of: table.view(atColumn: 0, row: 1, makeIfNecessary: true)))
            .performClick(nil)
        settle()
        XCTAssertEqual(texts(table), ["$ {2}", "a: {1}", "id: \"one\"", "b: [2]"])
        table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        XCTAssertEqual(model.tree?.selection, [1])
        try press(124, in: table)
        XCTAssertEqual(texts(table), ["$ {2}", "a: {1}", "id: \"one\"", "b: [2]", "0: {1}", "1: 3.50"])
        XCTAssertEqual(table.selectedRow, 3)
        try press(123, in: table)
        XCTAssertEqual(table.numberOfRows, 4)
        try press(124, .option, in: table)
        XCTAssertEqual(texts(table).suffix(4), ["b: [2]", "0: {1}", "id: \"two\"", "1: 3.50"])
        XCTAssertEqual(model.tree?.selection, [1])
        try press(123, .option, in: table)
        XCTAssertEqual(table.numberOfRows, 4)
        model.tree?.expand(toLevel: 1)
        settle()
        XCTAssertEqual(texts(table), ["$ {2}", "a: {1}", "b: [2]"])
    }

    func testCopiesSelection() throws {
        let table = try showTable(DocumentModel(text: sample))
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertTrue(NSApp.sendAction(#selector(NSText.copy(_:)), to: table, from: nil))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "{\n  \"id\": \"one\"\n}")
    }

    func testRightClickOffersCopyMenu() throws {
        try XCTSkipUnless(CGPreflightPostEventAccess(), "This Mac does not allow tests to post mouse events")
        let table = try showTable(DocumentModel(text: sample))
        NSApplication.shared.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        EventPump.run(for: 0.3)
        let menu = try XCTUnwrap(table.menu)
        let types = ["Copy as Type", "Copy as YAML"]
        let titlesByRow = [
            (0, ["Copy Value", "Copy Path", "Copy Path for jq"] + types + ["", "Add Item…", "Show in Raw"]),
            (2, ["Copy Value", "Copy Key", "Copy Path", "Copy Path for jq"] + types + ["Pin Value", "", "Add Item…", "Rename Key…", "Delete", "Show in Raw"])
        ]
        for (row, titles) in titlesByRow {
            let opened = expectation(forNotification: NSMenu.didBeginTrackingNotification, object: menu)
            let closed = expectation(forNotification: NSMenu.didEndTrackingNotification, object: menu)
            let area = table.rect(ofRow: row)
            let place = table.convert(NSPoint(x: area.midX, y: area.midY), to: nil)
            let window = try XCTUnwrap(table.window)
            RightClick(at: try EventPump.screenPoint(window.convertPoint(toScreen: place))).start()
            EventPump.run(for: 4) { menu.items.map(\.title) == titles }
            wait(for: [opened, closed], timeout: 4)
            XCTAssertEqual(menu.items.map(\.title), titles)
            guard menu.items.count == titles.count else { return }
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Copy Path"))
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), row == 0 ? "$" : "$.b")
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Copy Path for jq"))
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), row == 0 ? "." : ".b")
            let languages = try XCTUnwrap(menu.item(withTitle: "Copy as Type")?.submenu)
            XCTAssertEqual(languages.items.map(\.title), ["Swift", "TypeScript", "Go", "Kotlin", "JSON Schema"])
            languages.performActionForItem(at: 2)
            EventPump.run(for: 2) { NSPasteboard.general.string(forType: .string)?.hasPrefix("type ") == true }
            let isGo = NSPasteboard.general.string(forType: .string)?.hasPrefix(row == 0 ? "type Root struct {" : "type B []any")
            XCTAssertEqual(isGo, true)
        }
    }

    func testGoesToReferenceAndBack() async throws {
        let model = DocumentModel(text: #"""
        {"paths":{"order":{"$ref":"#/parts/Order"},"broken":{"$ref":"#/parts/None"}},"parts":{"Item":{"type":"object"},"Order":{"item":{"$ref":"#/parts/Item"}}}}
        """#)
        let table = try showTable(model)
        let tree = try XCTUnwrap(model.tree)
        XCTAssertNil(tree.reference(at: [0, 1]))
        XCTAssertNil(tree.reference(at: [1]))
        XCTAssertFalse(tree.history.canGoBack)
        tree.goToReference(at: [0, 0, 0])
        XCTAssertEqual(tree.selection, [1, 1])
        tree.goToReference(at: [1, 1, 0])
        settle()
        XCTAssertEqual(texts(table)[table.selectedRow], "Item: {1}")
        tree.goBack()
        XCTAssertEqual(tree.selection, [1, 1, 0])
        tree.goBack()
        XCTAssertEqual(tree.selection, [0, 0, 0])
        XCTAssertFalse(tree.history.canGoBack)
        tree.goForward()
        tree.goForward()
        XCTAssertEqual(tree.selection, [1, 0])
        XCTAssertFalse(tree.history.canGoForward)
        let restored = TreeModel(outline: tree.outline)
        restored.restore(tree.state)
        restored.goBack()
        XCTAssertEqual(restored.selection, [1, 1, 0])
        restored.show([0])
        XCTAssertFalse(restored.history.canGoForward)
    }

    func testKeepsTheTreeWhenTheFileIsReadAgain() async throws {
        let items = (0..<300).map { "{\"id\":\($0),\"tags\":[\"t\($0)\"]}" }.joined(separator: ",")
        let url = try temporaryFile("{\"items\":[\(items)],\"next\":null}")
        let model = DocumentModel()
        await model.open(url)
        let table = try showTable(model)
        let tree = try XCTUnwrap(model.tree)
        tree.show([0, 200, 1, 0])
        settle()
        table.scrollRowToVisible(table.selectedRow)
        settle()
        let place = table.visibleRect.minY
        let shown = texts(table)
        XCTAssertGreaterThan(place, 1_000)
        try Data("{\"total\":300,\"items\":[\(items)]}".utf8).write(to: url)
        await model.reload()
        settle()
        XCTAssertFalse(model.tree === tree)
        XCTAssertEqual(texts(table), ["$ {2}", "total: 300"] + shown.dropFirst().dropLast())
        XCTAssertEqual(model.tree?.selectedLocation?.description, "$.items[200].tags[0]")
        XCTAssertEqual(table.visibleRect.minY, place, accuracy: 1)
        await model.open(try temporaryFile("{\"items\":[[1]]}"))
        settle()
        XCTAssertEqual(texts(table), ["$ {1}", "items: [1]"])
        XCTAssertNil(model.tree?.selection)
    }

    func testShowsValueInRaw() async throws {
        let lines = (0..<20_000).map { "  {\"번호\": \($0), \"text\": \"😀 \($0)\"}" }
        let model = DocumentModel(text: "[\n" + lines.joined(separator: ",\n") + "\n]")
        _ = try showTable(model)
        XCTAssertTrue(model.canShowInRaw)
        for index in [15_000, 40] {
            await model.showInRaw([index, 1])
            XCTAssertEqual(model.mode, .raw)
            EventPump.run(for: 5) {
                self.descendant(NSTextView.self, of: self.window?.contentView)?.selectedRange().length ?? 0 > 0
            }
            let textView = try XCTUnwrap(descendant(NSTextView.self, of: window?.contentView))
            let selected = textView.selectedRange()
            XCTAssertEqual((textView.string as NSString).substring(with: selected), "\"😀 \(index)\"")
            let area = textView.firstRect(forCharacterRange: selected, actualRange: nil)
            let visible = textView.convert(textView.visibleRect, to: nil)
            XCTAssertTrue(try XCTUnwrap(window).convertToScreen(visible).contains(NSPoint(x: area.minX, y: area.midY)))
            model.mode = .tree
            settle()
        }
    }

    func testShowsThePlaceOfTheCursorInRaw() async throws {
        let model = DocumentModel(text: sample)
        model.mode = .raw
        show(model)
        let textView = try XCTUnwrap(descendant(NSTextView.self, of: window?.contentView))
        let place = (sample as NSString).range(of: "two").location
        textView.setSelectedRange(NSRange(location: place, length: 0))
        await model.cursorPlace.waitForLocation()
        XCTAssertEqual(model.cursorPlace.location?.description, "$.b[0].id")
        textView.insertText("{\"id\":0},", replacementRange: NSRange(location: (sample as NSString).range(of: "[{").location + 1, length: 0))
        await model.waitForParse()
        textView.setSelectedRange(NSRange(location: place + 10, length: 0))
        await model.cursorPlace.waitForLocation()
        XCTAssertEqual(model.cursorPlace.location?.description, "$.b[1].id")
        model.showInTree(at: try XCTUnwrap(model.cursorPlace.location))
        XCTAssertEqual(model.mode, .tree)
        XCTAssertEqual(model.tree?.selection, [1, 1, 0])
        await model.open(try temporaryFile("[1]"))
        XCTAssertNil(model.cursorPlace.location)
    }

    func testScrollsToMatchAndStartsNewDocumentAtTheTop() async throws {
        let model = DocumentModel(text: "[" + (0..<400).map { "\"item \($0)\"" }.joined(separator: ",") + "]")
        let table = try showTable(model)
        let tree = try XCTUnwrap(model.tree)
        tree.searchText = "item 300"
        await tree.waitForSearch()
        settle()
        XCTAssertEqual(table.selectedRow, 301)
        XCTAssertTrue(table.rows(in: table.visibleRect).contains(301))
        let cell = table.view(atColumn: 0, row: 301, makeIfNecessary: true) as? NSTableCellView
        let text = try XCTUnwrap(cell?.textField?.attributedStringValue)
        let match = (text.string as NSString).range(of: "item 300")
        XCTAssertNotNil(text.attribute(.backgroundColor, at: match.location, effectiveRange: nil))
        await model.open(try temporaryFile("[" + (0..<300).map(String.init).joined(separator: ",") + "]"))
        settle()
        XCTAssertEqual(table.numberOfRows, 301)
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertTrue(table.rows(in: table.visibleRect).contains(0))
    }
}
