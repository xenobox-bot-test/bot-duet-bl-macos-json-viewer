import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class TextSizeTests: XCTestCase {
    private var suiteName = ""
    private var textSize = TextSize()
    private var window: NSWindow?

    override func setUp() async throws {
        suiteName = "TextSizeTests-\(UUID().uuidString)"
        textSize = TextSize(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    private func show(_ text: String, mode: ViewMode) async throws -> NSView {
        _ = NSApplication.shared
        let tabs = DocumentTabs()
        tabs.selected.text = text
        tabs.selected.mode = mode
        await tabs.selected.waitForParse()
        await tabs.selected.table?.waitForTable()
        let size = NSSize(width: 820, height: 420)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 120), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: DocumentTabsView(tabs: tabs, textSize: textSize).frame(width: size.width, height: size.height)
        )
        window.makeKeyAndOrderFront(nil)
        self.window = window
        EventPump.run(for: 0.4)
        return try XCTUnwrap(window.contentView)
    }

    private func descendant<T: NSView>(_ type: T.Type, of view: NSView, where matches: (T) -> Bool = { _ in true }) -> T? {
        if let match = view as? T, matches(match) { return match }
        for subview in view.subviews {
            if let match = descendant(type, of: subview, where: matches) { return match }
        }
        return nil
    }

    func testKeepsSizeWithinBounds() throws {
        XCTAssertEqual(textSize.points, 12)
        for _ in 0..<20 { textSize.increase() }
        XCTAssertEqual(textSize.points, 24)
        XCTAssertFalse(textSize.canIncrease)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        XCTAssertEqual(TextSize(defaults: defaults).points, 24)
        for _ in 0..<20 { textSize.decrease() }
        XCTAssertEqual(textSize.points, 9)
        XCTAssertFalse(textSize.canDecrease)
        textSize.reset()
        XCTAssertEqual(TextSize(defaults: defaults).points, 12)
    }

    private func checkTable(_ text: String, mode: ViewMode) async throws {
        let view = try await show(text, mode: mode)
        let tableView = try XCTUnwrap(descendant(NSTableView.self, of: view) { $0.numberOfRows > 500 })
        let clipView = try XCTUnwrap(tableView.enclosingScrollView?.contentView)
        let topRow = { tableView.row(at: NSPoint(x: 10, y: clipView.bounds.minY + clipView.contentInsets.top + 2)) }
        let font = { () -> NSFont? in
            let cell = tableView.view(atColumn: tableView.numberOfColumns - 1, row: topRow() + 2, makeIfNecessary: true)
            let field = (cell as? NSTableCellView)?.textField
            guard let text = field?.attributedStringValue, text.length > 0 else { return field?.font }
            return text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        }
        XCTAssertEqual(tableView.rowHeight, 20)
        XCTAssertEqual(font()?.pointSize, 12)
        clipView.scroll(to: NSPoint(x: 0, y: 6_000))
        EventPump.run(for: 0.2)
        let row = topRow()
        XCTAssertGreaterThan(row, 100)
        for _ in 0..<3 { textSize.increase() }
        EventPump.run(for: 0.3)
        XCTAssertEqual(tableView.rowHeight, 27)
        XCTAssertEqual(font()?.pointSize, 16)
        XCTAssertEqual(Double(topRow()), Double(row), accuracy: 1)
        textSize.reset()
        EventPump.run(for: 0.3)
        XCTAssertEqual(tableView.rowHeight, 20)
        XCTAssertEqual(Double(topRow()), Double(row), accuracy: 1)
    }

    func testResizesTree() async throws {
        try await checkTable("[" + (1...1_000).map { "\($0)" }.joined(separator: ",") + "]", mode: .tree)
    }

    func testResizesLog() async throws {
        try await checkTable((1...1_000).map { "{\"message\":\"line \($0)\"}" }.joined(separator: "\n"), mode: .tree)
    }

    func testResizesArrayTable() async throws {
        try await checkTable("[" + (1...1_000).map { "{\"id\":\"n\($0)\"}" }.joined(separator: ",") + "]", mode: .table)
    }

    func testResizesTextAndItsNumbers() async throws {
        let view = try await show("[\n" + (1...1_000).map { "\($0)" }.joined(separator: ",\n") + "\n]", mode: .raw)
        let textView = try XCTUnwrap(descendant(NSTextView.self, of: view) { $0.enclosingScrollView?.superview is NumberedTextView })
        let scrollView = try XCTUnwrap(textView.enclosingScrollView)
        let ruler = try XCTUnwrap((scrollView.superview as? NumberedTextView)?.lineNumbers)
        textView.scroll(NSPoint(x: 0, y: 5_000))
        EventPump.run(for: 0.3)
        let before = ruler.visibleLabels()
        for _ in 0..<3 { textSize.increase() }
        EventPump.run(for: 0.3)
        let after = ruler.visibleLabels()
        XCTAssertEqual(scrollView.magnification, 16.0 / 12, accuracy: 0.001)
        XCTAssertEqual(after.first?.line, before.first?.line)
        XCTAssertLessThan(after.count, before.count)
        XCTAssertEqual(try XCTUnwrap(after.first).height, try XCTUnwrap(before.first).height * 16 / 12, accuracy: 0.5)
    }
}
