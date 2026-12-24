import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class OpeningPerformanceTests: XCTestCase {
    private static let copies = 8
    private static let longestStall = 0.1

    override func setUp() async throws {
        try Measurement.requireOptimizedBuild()
    }

    private func file(_ name: String, _ parts: [Data]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        for part in parts { try handle.write(contentsOf: part) }
        return url
    }

    private func documentFile() throws -> URL {
        let records = LargeInput.document.dropFirst(2).dropLast(2)
        let separator = Data(",\n".utf8)
        let parts = (0..<Self.copies).flatMap { $0 == 0 ? [records] : [separator, records] }
        return try file("huge.json", [Data("[\n".utf8)] + parts + [Data("\n]".utf8)])
    }

    private func showWindow(_ model: DocumentModel) -> NSWindow {
        _ = NSApplication.shared
        let size = NSSize(width: 900, height: 600)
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
        return window
    }

    private func textView(in view: NSView?) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        return view?.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    private func wait(for seconds: Double, until isDone: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !isDone(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(isDone())
    }

    private func measureOpening(_ url: URL, mode: ViewMode) async throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let model = DocumentModel()
        model.mode = mode
        let window = showWindow(model)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let monitor = StallMonitor()
        let start = ContinuousClock.now
        await model.open(url)
        let opened = start.duration(to: .now)
        let openingStall = monitor.longest
        await model.waitForParse()
        if mode == .raw || mode == .formatted {
            try await wait(for: 5) { self.textView(in: window.contentView) != nil }
            let textView = try XCTUnwrap(textView(in: window.contentView))
            let text = mode == .raw ? model.text : model.formattedText
            let length = await Task.detached { text.utf16.count }.value
            try await wait(for: 40) { textView.textStorage?.length == length }
        }
        let shown = start.duration(to: .now)
        try await Task.sleep(for: .milliseconds(300))
        let firstStall = await monitor.stop()
        let replacing = StallMonitor()
        await model.open(url)
        try await Task.sleep(for: .milliseconds(1_500))
        let secondStall = await replacing.stop()
        Measurement.report(
            "open \(Int(Measurement.megabytes(size))) MB as \(mode.rawValue)",
            "read \(opened), shown \(shown), stall while reading \(openingStall), longest stall \(firstStall), when replacing \(secondStall)"
        )
        XCTAssertTrue(model.hasDocument)
        XCTAssertLessThan(firstStall, .seconds(Self.longestStall))
        XCTAssertLessThan(secondStall, .seconds(Self.longestStall))
    }

    func testOpensHugeLog() async throws {
        let lines = Array(repeating: LargeInput.lines, count: Self.copies)
        try await measureOpening(try file("huge.log", lines), mode: .tree)
    }

    func testOpensHugeDocumentAsRaw() async throws {
        try await measureOpening(try documentFile(), mode: .raw)
    }

    func testMeasuresPartsOfReplacingHugeText() async throws {
        for usesNewLayoutManager in [false, true] {
            let model = DocumentModel()
            model.mode = .raw
            let window = showWindow(model)
            defer { window.close() }
            await model.open(try documentFile())
            let text = model.text
            let length = await Task.detached { text.utf16.count }.value
            let textView = try XCTUnwrap(textView(in: window.contentView))
            try await wait(for: 30) { textView.textStorage?.length == length }
            try await Task.sleep(for: .seconds(1))
            let layoutManager = try XCTUnwrap(textView.layoutManager)
            let container = try XCTUnwrap(textView.textContainer)
            let name = usesNewLayoutManager ? "new layout manager" : "same layout manager"
            Measurement.report("laid out characters", "\(layoutManager.firstUnlaidCharacterIndex()) of \(length)")
            if usesNewLayoutManager {
                Measurement.seconds("\(name): replace layout manager") {
                    let fresh = NSLayoutManager()
                    fresh.allowsNonContiguousLayout = true
                    container.replaceLayoutManager(fresh)
                }
            }
            let storage = try XCTUnwrap(textView.textStorage)
            Measurement.seconds("\(name): replace storage") {
                textView.layoutManager?.replaceTextStorage(NSTextStorage())
            }
            Measurement.seconds("\(name): set short text") { textView.string = "[1]" }
            let released = withExtendedLifetime(layoutManager) { storage.length }
            XCTAssertEqual(released, length)
            var copy: String? = String(decoding: Array(text.utf8), as: UTF8.self)
            Measurement.seconds("release string") { copy = nil }
            XCTAssertNil(copy)
        }
    }

    func testOpensLargeDocumentAsFormatted() async throws {
        try await measureOpening(try file("large.json", [LargeInput.document]), mode: .formatted)
    }

    func testCancelStopsQuickly() async throws {
        let model = DocumentModel(text: "[1]")
        let url = try documentFile()
        let task = Task { await model.open(url) }
        try await wait(for: 10) { (model.loading?.fraction ?? 0) > 0.3 }
        let start = ContinuousClock.now
        model.cancelLoading()
        await task.value
        let elapsed = start.duration(to: .now)
        Measurement.report("stop opening after cancel", "\(elapsed)")
        XCTAssertLessThan(elapsed, .milliseconds(500))
        XCTAssertEqual(model.text, "[1]")
    }
}

@MainActor
private final class StallMonitor {
    private(set) var longest = Duration.zero
    private var task: Task<Void, Never>?

    init() {
        task = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1))
                let now = ContinuousClock.now
                guard let self else { return }
                longest = max(longest, last.duration(to: now))
                last = now
            }
        }
    }

    func stop() async -> Duration {
        task?.cancel()
        await task?.value
        return longest
    }
}
