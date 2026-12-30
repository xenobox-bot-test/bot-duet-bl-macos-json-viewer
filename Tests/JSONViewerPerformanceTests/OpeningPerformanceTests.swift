import AppKit
import SwiftUI
import XCTest
import JSONViewerCore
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

    private func documentFile(_ document: Data = LargeInput.document) throws -> URL {
        let records = document.dropFirst(2).dropLast(2)
        let separator = Data(",\n".utf8)
        let parts = (0..<Self.copies).flatMap { $0 == 0 ? [records] : [separator, records] }
        return try file("huge.json", [Data("[\n".utf8)] + parts + [Data("\n]".utf8)])
    }

    private func showWindow(_ model: DocumentModel) -> NSWindow {
        showWindow(ContentView(model: model))
    }

    private func showWindow(_ view: some View) -> NSWindow {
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
            rootView: view.frame(width: size.width, height: size.height)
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
        let firstValue = model.jsonValue
        let replacing = StallMonitor()
        let replacingStart = ContinuousClock.now
        await model.open(url)
        let replaced = replacingStart.duration(to: .now)
        try await Task.sleep(for: .milliseconds(1_500))
        let secondStall = await replacing.stop()
        Measurement.report(
            "open \(Int(Measurement.megabytes(size))) MB \(url.pathExtension) as \(mode.rawValue)",
            "read \(opened), shown \(shown), stall while reading \(openingStall), longest stall \(firstStall), when replacing \(secondStall)"
        )
        let (isSame, _) = Measurement.seconds("compare equal documents") { firstValue == model.jsonValue }
        XCTAssertTrue(isSame)
        Measurement.report("stalls when opening", "\(monitor.stalls), read at \(opened)")
        Measurement.report("stalls when replacing", "\(replacing.stalls), read at \(replaced)")
        XCTAssertTrue(model.hasDocument)
        XCTAssertLessThan(firstStall, .seconds(Self.longestStall))
        XCTAssertLessThan(secondStall, .seconds(Self.longestStall))
    }

    func testOpensHugeDocumentAsTree() async throws {
        try await measureOpening(try documentFile(), mode: .tree)
    }

    func testChangesHugeTreeWithoutStalling() async throws {
        let model = DocumentModel()
        await model.open(try documentFile())
        let tree = try XCTUnwrap(model.tree)
        let rows = tree.outline.rows.count
        let window = showWindow(model)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let monitor = StallMonitor()
        tree.toggle([rows / 2])
        try await Task.sleep(for: .milliseconds(200))
        tree.selection = [rows / 2, 0]
        tree.setSelectionExpanded(true)
        tree.toggle([3])
        try await Task.sleep(for: .milliseconds(200))
        let stall = await monitor.stop()
        Measurement.report("change tree of \(rows) rows in a window", "longest stall \(stall)")
        XCTAssertGreaterThan(tree.outline.rows.count, rows)
        XCTAssertLessThan(stall, .seconds(Self.longestStall))
    }

    func testOpensHugeLog() async throws {
        let lines = Array(repeating: LargeInput.lines, count: Self.copies)
        try await measureOpening(try file("huge.log", lines), mode: .tree)
    }

    func testOpensHugeCommaSeparatedFile() async throws {
        let rows = (0..<LargeInput.recordCount).map { index in
            "\(index),user\(index)@example.com,\"Seoul, 서울 \(index % 25)\",\(Double(index) / 8),\(index % 3 == 0),2026-12-25T10:00:00Z\r\n"
        }
        let header = Data("id,email,city,score,active,created\r\n".utf8)
        let part = Data(rows.joined().utf8)
        let url = try file("huge.csv", [header] + Array(repeating: part, count: Self.copies))
        let data = try Data(contentsOf: url)
        let (value, seconds) = try Measurement.seconds("read \(Int(Measurement.megabytes(data.count))) MB CSV") {
            try CSVParser().parse(data)
        }
        XCTAssertEqual(value.childCount, LargeInput.recordCount * Self.copies)
        XCTAssertEqual(value[1]?["city"], .string("Seoul, 서울 1"))
        XCTAssertLessThan(seconds, 4)
        try await measureOpening(url, mode: .tree)
    }

    private func compress(_ url: URL) throws -> URL {
        let gzip = try Process.run(URL(fileURLWithPath: "/usr/bin/gzip"), arguments: ["-1", url.path])
        gzip.waitUntilExit()
        XCTAssertEqual(gzip.terminationStatus, 0)
        let compressed = url.appendingPathExtension("gz")
        addTeardownBlock { try? FileManager.default.removeItem(at: compressed) }
        return compressed
    }

    func testOpensHugeCompressedLog() async throws {
        let url = try file("huge.log", Array(repeating: LargeInput.lines, count: Self.copies))
        let compressed = try compress(url)
        let stored = try Data(contentsOf: compressed)
        let (data, seconds) = try Measurement.seconds("unpack huge log") { try GzipDecoder().decode(stored) }
        XCTAssertEqual(data.count, LargeInput.lines.count * Self.copies)
        XCTAssertLessThan(seconds, 3)
        try await measureOpening(compressed, mode: .tree)
    }

    func testOpensHugeDocumentAsRaw() async throws {
        try await measureOpening(try documentFile(), mode: .raw)
    }

    func testOpensLargeDocumentAsFormatted() async throws {
        try await measureOpening(try file("large.json", [LargeInput.document]), mode: .formatted)
    }

    private func edited(_ data: Data) -> Data {
        Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"tags\":[\"api\"", with: "\"tags\":[\"app\"").utf8)
    }

    private func measureComparing(_ name: String, _ url: URL, with other: URL) async throws {
        let model = DocumentModel()
        await model.open(url)
        let window = showWindow(model)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let monitor = StallMonitor()
        let start = ContinuousClock.now
        await model.compare(with: other)
        let compared = start.duration(to: .now)
        try await Task.sleep(for: .milliseconds(1_000))
        let firstStall = await monitor.stop()
        let replacing = StallMonitor()
        await model.compare(with: other)
        try await Task.sleep(for: .milliseconds(1_000))
        let secondStall = await replacing.stop()
        let filtering = StallMonitor()
        for isHidden in [true, false] {
            model.comparison?.setHidden(isHidden, .changed)
            await model.comparison?.waitForFilter()
            try await Task.sleep(for: .milliseconds(100))
        }
        let filterStall = await filtering.stop()
        Measurement.report(
            "compare \(name) with \(model.comparison?.diff.changes.count ?? 0) changes",
            "ready \(compared), longest stall \(firstStall), when replacing \(secondStall), when filtering \(filterStall), \(monitor.stalls), \(replacing.stalls)"
        )
        XCTAssertEqual(model.comparison?.diff.changes.count, LargeInput.recordCount * Self.copies)
        XCTAssertLessThan(firstStall, .seconds(Self.longestStall))
        XCTAssertLessThan(secondStall, .seconds(Self.longestStall))
        XCTAssertLessThan(filterStall, .seconds(Self.longestStall))
    }

    func testComparesHugeDocumentsWithoutStalling() async throws {
        try await measureComparing(
            "documents", try documentFile(), with: try documentFile(edited(LargeInput.document))
        )
    }

    func testComparesHugeLogsWithoutStalling() async throws {
        try await measureComparing(
            "logs",
            try file("huge.log", Array(repeating: LargeInput.lines, count: Self.copies)),
            with: try file("other.log", Array(repeating: edited(LargeInput.lines), count: Self.copies))
        )
    }

    func testMovesBetweenHugeTabsWithoutStalling() async throws {
        let tabs = DocumentTabs()
        await tabs.open([
            try file("huge.log", Array(repeating: LargeInput.lines, count: Self.copies)), try documentFile()
        ])
        XCTAssertEqual(tabs.tabs.count, 2)
        let window = showWindow(DocumentTabsView(tabs: tabs))
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let moving = StallMonitor()
        for _ in 0..<4 {
            tabs.selectNext()
            try await Task.sleep(for: .milliseconds(250))
        }
        let movingStall = await moving.stop()
        let closing = StallMonitor()
        tabs.close(tabs.selected)
        try await Task.sleep(for: .milliseconds(1_500))
        let closingStall = await closing.stop()
        Measurement.report("move between huge tabs", "longest stall \(movingStall), when closing \(closingStall)")
        Measurement.report("stalls when moving between tabs", "\(moving.stalls)")
        XCTAssertLessThan(movingStall, .seconds(Self.longestStall))
        XCTAssertLessThan(closingStall, .seconds(Self.longestStall))
    }

    func testResizesHugeTextWithoutStalling() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "\(UUID().uuidString)"))
        let textSize = TextSize(defaults: defaults)
        let tabs = DocumentTabs()
        await tabs.open([try documentFile()])
        await tabs.selected.waitForParse()
        for mode in [ViewMode.raw, .tree] {
            tabs.selected.mode = mode
            let window = showWindow(DocumentTabsView(tabs: tabs, textSize: textSize))
            defer { window.close() }
            if mode == .raw {
                let length = tabs.selected.text.utf16.count
                try await wait(for: 40) { self.textView(in: window.contentView)?.textStorage?.length == length }
            }
            try await Task.sleep(for: .milliseconds(500))
            let monitor = StallMonitor()
            for _ in 0..<3 {
                textSize.increase()
                try await Task.sleep(for: .milliseconds(150))
            }
            textSize.reset()
            try await Task.sleep(for: .milliseconds(150))
            let stall = await monitor.stop()
            Measurement.report("resize huge text as \(mode.rawValue)", "longest stall \(stall)")
            XCTAssertLessThan(stall, .seconds(Self.longestStall))
        }
    }

    func testShowsHugeTableWithoutStalling() async throws {
        let model = DocumentModel()
        await model.open(try documentFile())
        let window = showWindow(model)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let opening = StallMonitor()
        let start = ContinuousClock.now
        model.mode = .table
        let table = try XCTUnwrap(model.table)
        await table.waitForTable()
        let shown = start.duration(to: .now)
        try await Task.sleep(for: .milliseconds(300))
        let openingStall = await opening.stop()
        let sorting = StallMonitor()
        let column = try XCTUnwrap(table.table?.columns.first { $0.name == "http.status" })
        let sortStart = ContinuousClock.now
        table.sort(TableModel.Sorting(column: column, ascending: false))
        await table.waitForTable()
        let sorted = sortStart.duration(to: .now)
        try await Task.sleep(for: .milliseconds(300))
        let sortingStall = await sorting.stop()
        let filtering = StallMonitor()
        let filterStart = ContinuousClock.now
        table.filterText = "items/79999"
        await table.waitForTable()
        let filtered = filterStart.duration(to: .now)
        try await Task.sleep(for: .milliseconds(300))
        let filteringStall = await filtering.stop()
        Measurement.report("filter table", "ready \(filtered), longest stall \(filteringStall)")
        XCTAssertEqual(table.rowCount, Self.copies)
        XCTAssertLessThan(filtered, .seconds(4))
        XCTAssertLessThan(filteringStall, .seconds(Self.longestStall))
        Measurement.report(
            "show table of \(LargeInput.recordCount * Self.copies) rows",
            "ready \(shown), longest stall \(openingStall), sorted \(sorted), longest stall \(sortingStall)"
        )
        XCTAssertEqual(table.table?.elements.count, LargeInput.recordCount * Self.copies)
        XCTAssertLessThan(openingStall, .seconds(Self.longestStall))
        XCTAssertLessThan(sortingStall, .seconds(Self.longestStall))
        XCTAssertLessThan(shown, .seconds(4))
        XCTAssertLessThan(sorted, .seconds(4))
    }

    func testWrapsLongTextWithoutStalling() async throws {
        let document = LargeInput.document.prefix(7 * 1_048_576)
        let oneLine = Data(document.map { $0 == 10 ? 32 : $0 })
        for (name, data) in [("many lines", Data(document)), ("one line", oneLine.prefix(1_048_576))] {
            let buffer = TextBuffer(String(decoding: data, as: UTF8.self))
            let window = showWindow(CodeTextView(buffer: buffer, revision: buffer.revision))
            defer { window.close() }
            let length = buffer.text.utf16.count
            try await wait(for: 20) { self.textView(in: window.contentView)?.textStorage?.length == length }
            try await Task.sleep(for: .milliseconds(500))
            let textView = try XCTUnwrap(textView(in: window.contentView))
            let coordinator = try XCTUnwrap(textView.delegate as? CodeTextView.Coordinator)
            var stalls: [Duration] = []
            for wraps in [true, false, true] {
                if stalls.count == 2 {
                    textView.scrollRangeToVisible(NSRange(location: length / 2, length: 0))
                    try await Task.sleep(for: .milliseconds(300))
                }
                let monitor = StallMonitor()
                coordinator.wrapLines(wraps)
                try await Task.sleep(for: .milliseconds(500))
                stalls.append(await monitor.stop())
            }
            Measurement.report("wrap \(name) of \(data.count) bytes", "longest stall \(stalls[0]), when undone \(stalls[1]), in the middle \(stalls[2])")
            if name == "many lines" { XCTAssertLessThan(stalls.max() ?? .zero, .seconds(Self.longestStall)) }
        }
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
    private(set) var stalls: [String] = []
    private let start = ContinuousClock.now
    private let control = ControlThread()
    private let usualFixedWork = StallMonitor.timeFixedWork()
    private var task: Task<Void, Never>?

    init() {
        task = Task { [weak self] in
            var last = ContinuousClock.now
            var lastWork = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1))
                let now = ContinuousClock.now
                let work = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                guard let self else { return }
                let gap = last.duration(to: now)
                longest = max(longest, gap)
                if gap > .milliseconds(30) {
                    stalls.append(
                        "\(gap) at \(start.duration(to: last)), working \((work - lastWork) / 1_000_000) ms, "
                            + "fixed work \(StallMonitor.timeFixedWork()) then, \(usualFixedWork) before"
                    )
                }
                last = .now
                lastWork = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            }
        }
    }

    func stop() async -> Duration {
        task?.cancel()
        await task?.value
        for gap in control.stop() { stalls.append("other thread waited \(gap)") }
        return longest
    }

    private static func timeFixedWork() -> Duration {
        let start = ContinuousClock.now
        var value = UInt64(getpid())
        for _ in 0..<200_000 { value = value &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407 }
        return value == 0 ? .zero : start.duration(to: .now)
    }
}

private final class ControlThread: @unchecked Sendable {
    private let lock = NSLock()
    private var isStopped = false
    private var gaps: [String] = []

    init() {
        let thread = Thread { [weak self] in
            let start = ContinuousClock.now
            var last = start
            while true {
                usleep(1_000)
                let now = ContinuousClock.now
                guard let self else { return }
                let gap = last.duration(to: now)
                lock.lock()
                if gap > .milliseconds(15) { gaps.append("\(gap) at \(start.duration(to: last))") }
                let isDone = isStopped
                lock.unlock()
                if isDone { return }
                last = now
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        isStopped = true
        return gaps
    }
}
