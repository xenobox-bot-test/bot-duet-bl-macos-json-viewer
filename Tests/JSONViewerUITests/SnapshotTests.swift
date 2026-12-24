import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class SnapshotTests: XCTestCase {
    private let sample = """
    {
      "service": "checkout",
      "healthy": true,
      "latency": 12.5,
      "owner": null,
      "events": [
        {"level": "info", "message": "주문 접수"},
        {"level": "error", "message": "payment timeout", "code": 504}
      ]
    }
    """

    private func descendant<T: NSView>(_ type: T.Type, of view: NSView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { self.descendant(type, of: $0) }.first
    }

    private func color(at text: String, in textView: NSTextView) throws -> NSColor? {
        let range = (textView.string as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound)
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        return layoutManager.temporaryAttribute(
            .foregroundColor,
            atCharacterIndex: range.location,
            effectiveRange: nil
        ) as? NSColor
    }

    @discardableResult
    private func render(_ view: some View, name: String) throws -> NSView {
        _ = NSApplication.shared
        let size = NSSize(width: 820, height: 520)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        window.close()
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(data.count, 4_000)
        guard let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return hosting }
        let folder = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent("\(name).png"))
        return hosting
    }

    func testRendersTree() throws {
        let model = DocumentModel(text: sample)
        model.expandAll()
        model.selection = [4, 1, 2]
        let view = try render(ContentView(model: model), name: "tree")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.numberOfRows, model.outline?.rows.count)
    }

    func testRendersFormattedText() async throws {
        let model = DocumentModel(text: sample)
        model.mode = .formatted
        await model.waitForParse()
        XCTAssertFalse(model.formattedText.isEmpty)
        let view = try render(ContentView(model: model), name: "formatted")
        let textView = try XCTUnwrap(descendant(NSTextView.self, of: view))
        XCTAssertFalse(textView.isEditable)
        XCTAssertEqual(try color(at: "\"service\"", in: textView), SyntaxPalette.keyColor)
        XCTAssertEqual(try color(at: "\"checkout\"", in: textView), SyntaxPalette.stringColor)
        XCTAssertEqual(try color(at: "12.5", in: textView), SyntaxPalette.numberColor)
        XCTAssertEqual(try color(at: "true", in: textView), SyntaxPalette.literalColor)
    }

    func testRendersRawText() throws {
        let model = DocumentModel(text: sample)
        model.mode = .raw
        let view = try render(ContentView(model: model), name: "raw")
        let textView = try XCTUnwrap(descendant(NSTextView.self, of: view))
        XCTAssertTrue(textView.isEditable)
        XCTAssertEqual(textView.string, sample)
    }

    func testRendersError() throws {
        try render(ContentView(model: DocumentModel(text: "{\n  \"a\": [1, 2\n}")), name: "error")
    }
}
