import AppKit
import SwiftUI
import XCTest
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

    private func showTable(_ model: DocumentModel) throws -> NSTableView {
        _ = NSApplication.shared
        let size = NSSize(width: 600, height: 300)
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
        self.window = window
        settle()
        return try XCTUnwrap(descendant(NSTableView.self, of: window.contentView))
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

    private func press(_ keyCode: UInt16, in table: NSTableView) throws {
        table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: table.window?.windowNumber ?? 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode
        )))
        settle()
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
    }

    func testCopiesSelectionAndOffersMenu() throws {
        let model = DocumentModel(text: sample)
        let table = try showTable(model)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertTrue(NSApp.sendAction(#selector(NSText.copy(_:)), to: table, from: nil))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "{\n  \"id\": \"one\"\n}")
        for (row, titles) in [(0, ["Copy Value", "Copy Path"]), (2, ["Copy Value", "Copy Key", "Copy Path"])] {
            let area = table.rect(ofRow: row)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: .rightMouseDown, location: table.convert(NSPoint(x: area.midX, y: area.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: table.window?.windowNumber ?? 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            let menu = try XCTUnwrap(table.menu(for: event))
            menu.update()
            XCTAssertEqual(menu.items.map(\.title), titles)
            menu.performActionForItem(at: titles.count - 1)
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), row == 0 ? "$" : "$.b")
        }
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
        model.text = "[" + (0..<300).map(String.init).joined(separator: ",") + "]"
        await model.waitForParse()
        settle()
        XCTAssertEqual(table.numberOfRows, 301)
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertTrue(table.rows(in: table.visibleRect).contains(0))
    }
}
