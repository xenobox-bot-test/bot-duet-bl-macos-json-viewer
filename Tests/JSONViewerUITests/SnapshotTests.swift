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

    private func render(_ view: some View, name: String) throws {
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
        guard let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        let folder = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent("\(name).png"))
    }

    func testRendersTree() throws {
        let model = DocumentModel(text: sample)
        model.expandAll()
        model.selection = [4, 1, 2]
        try render(ContentView(model: model), name: "tree")
    }

    func testRendersRawText() throws {
        let model = DocumentModel(text: sample)
        model.mode = .raw
        try render(ContentView(model: model), name: "raw")
    }

    func testRendersError() throws {
        try render(ContentView(model: DocumentModel(text: "{\n  \"a\": [1, 2\n}")), name: "error")
    }
}
