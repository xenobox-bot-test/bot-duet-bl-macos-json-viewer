import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerCore
@testable import JSONViewerUI

@MainActor
final class SwitchingDiagnosticTests: XCTestCase {
    override func setUp() async throws {
        try Measurement.requireOptimizedBuild()
    }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try Data(text.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func longestPass(for seconds: Double = 0.15) -> Double {
        let end = Date().addingTimeInterval(seconds)
        var longest = 0.0
        while Date() < end {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002))
            longest = max(longest, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000)
        }
        return longest
    }

    private func makeWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        return window
    }

    private func report(_ name: String, _ values: [Double]) {
        let sorted = values.sorted()
        let text = [values[0], sorted[sorted.count / 2], sorted[sorted.count - 1]].map { String(format: "%.1f", $0) }
        print("[switch] \(name): first \(text[0]) median \(text[1]) max \(text[2]) ms")
    }

    private func measureModes(_ name: String, _ model: DocumentModel) {
        let window = makeWindow()
        window.contentView = NSHostingView(rootView: ContentView(model: model).frame(width: 900, height: 600))
        _ = longestPass()
        for (from, to) in [(ViewMode.tree, ViewMode.diff), (.diff, .tree), (.tree, .raw), (.raw, .diff), (.raw, .tree), (.tree, .formatted)] {
            var values: [Double] = []
            for _ in 0..<10 {
                model.mode = from
                _ = longestPass()
                model.mode = to
                values.append(longestPass())
            }
            report("\(name) \(from.rawValue) to \(to.rawValue)", values)
        }
        window.close()
    }

    private func measurePiece(_ name: String, _ view: some View) {
        let window = makeWindow()
        var shown: [Double] = []
        var hidden: [Double] = []
        for _ in 0..<10 {
            window.contentView = NSView()
            hidden.append(longestPass(for: 0.08))
            window.contentView = NSHostingView(rootView: view.frame(width: 900, height: 600))
            shown.append(longestPass(for: 0.1))
        }
        report("show \(name)", shown)
        report("hide \(name)", hidden)
        window.close()
    }

    func testMeasuresSwitching() async throws {
        let logText = (0..<2_000).map { #"{"level":"\#($0 % 2 == 0 ? "info" : "error")","msg":"line \#($0)","http":{"status":\#($0)}}"# }.joined(separator: "\n")
        let log = DocumentModel(text: logText)
        await log.compare(with: try file("other.log", logText.replacingOccurrences(of: "line", with: "row")))
        let documentText = "[" + (0..<2_000).map { #"{"id":\#($0),"name":"item"}"# }.joined(separator: ",") + "]"
        let document = DocumentModel(text: documentText)
        await document.compare(with: try file("other.json", documentText.replacingOccurrences(of: "item", with: "row")))
        measureModes("log", log)
        measureModes("document", document)
        let logModel = try XCTUnwrap(log.log)
        let comparison = try XCTUnwrap(log.comparison)
        let tree = try XCTUnwrap(document.tree)
        measurePiece("empty", Color.clear)
        measurePiece("log browser", LogBrowserView(log: logModel, isFollowing: false, onExport: {}))
        measurePiece("log filter bar", LogFilterBar(log: logModel, onExport: {}))
        measurePiece("log table", LogTableView(
            log: logModel, revision: logModel.listRevision, selection: nil, keyword: "", columns: [], isFollowing: false
        ))
        measurePiece("diff view", DiffView(comparison: comparison))
        measurePiece("diff table", DiffTableView(comparison: comparison, revision: comparison.listRevision))
        measurePiece("tree view", TreeView(model: tree))
        measurePiece("tree search bar", TreeSearchBar(tree: tree))
        measurePiece("status bar", StatusBar(model: log))
        measurePiece("empty content", ContentView(model: DocumentModel()))
        let raw = DocumentModel(text: "[1]")
        raw.mode = .raw
        measurePiece("raw content", ContentView(model: raw))
    }
}
