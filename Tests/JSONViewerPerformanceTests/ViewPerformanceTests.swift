import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class ViewPerformanceTests: XCTestCase {
    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func show(_ model: DocumentModel) -> NSWindow {
        _ = NSApplication.shared
        let size = NSSize(width: 900, height: 600)
        let hosting = NSHostingView(rootView: ContentView(model: model).frame(width: size.width, height: size.height))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        window.layoutIfNeeded()
        window.displayIfNeeded()
        return window
    }

    private func openAndShow(_ name: String, _ data: Data, mode: ViewMode) async throws {
        try Measurement.requireOptimizedBuild()
        let model = DocumentModel()
        let url = try file(name, data)
        let start = ContinuousClock.now
        await model.open(url)
        Measurement.report("open \(name)", "\(start.duration(to: .now))")
        model.mode = mode
        await model.waitForParse()
        let (window, seconds) = Measurement.seconds("show \(name) as \(mode.rawValue)") { show(model) }
        window.close()
        XCTAssertLessThan(seconds, 5)
        XCTAssertLessThan(start.duration(to: .now), .seconds(10))
    }

    func testShowsLargeTree() async throws {
        try await openAndShow("large.json", LargeInput.document, mode: .tree)
    }

    func testShowsLargeLog() async throws {
        try await openAndShow("large.ndjson", LargeInput.lines, mode: .tree)
    }

    func testShowsLargeFormattedText() async throws {
        try await openAndShow("large.json", LargeInput.document, mode: .formatted)
    }

    func testShowsLargeRawText() async throws {
        try await openAndShow("large.json", LargeInput.document, mode: .raw)
    }
}
