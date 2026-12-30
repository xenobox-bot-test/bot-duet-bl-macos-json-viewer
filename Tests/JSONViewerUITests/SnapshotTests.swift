import AppKit
import JSONViewerCore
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
        model.tree?.expandAll()
        model.tree?.selection = [4, 1, 2]
        let view = try render(ContentView(model: model), name: "tree")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.numberOfRows, model.tree?.outline.rows.count)
    }

    func testRendersFolder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let logs = folder.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(sample.utf8).write(to: folder.appendingPathComponent("checkout.json"))
        try Data("20:00:01 INFO started".utf8).write(to: logs.appendingPathComponent("server.log"))
        let tabs = DocumentTabs()
        await tabs.open([folder, folder.appendingPathComponent("checkout.json")])
        await tabs.selected.waitForParse()
        await tabs.folder.waitForListing()
        XCTAssertEqual(tabs.folder.files.count, 2)
        try render(DocumentTabsView(tabs: tabs), name: "folder")
    }

    func testRendersPinnedValues() throws {
        let model = DocumentModel(text: #"{"jobs":{"left":2,"names":["a","b"]},"state":"on"}"#)
        let root = try XCTUnwrap(model.tree?.outline.root)
        for path in [[0, 0], [1]] as [TreePath] {
            model.pinnedValues.toggle(try XCTUnwrap(model.tree?.outline.location(of: path)), in: root)
        }
        model.pinnedValues.read(try JSONParser().parse(#"{"jobs":{"left":1}}"#))
        let view = try render(ContentView(model: model), name: "pinned-values")
        XCTAssertNotNil(descendant(NSTableView.self, of: view))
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

    func testRendersSearchResults() async throws {
        let model = DocumentModel(text: sample)
        let tree = try XCTUnwrap(model.tree)
        tree.searchText = "TIMEOUT"
        await tree.waitForSearch()
        try render(ContentView(model: model), name: "search")
    }

    func testRendersRecentFiles() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recentFiles = RecentFiles(defaults: defaults)
        for path in ["/logs/staging/server.log", "/logs/production/server.log", "/data/orders.json"] {
            recentFiles.add(URL(fileURLWithPath: path))
        }
        try render(ContentView(model: DocumentModel(recentFiles: recentFiles)), name: "recent-files")
    }

    func testRendersLog() throws {
        let model = DocumentModel(text: """
        {"time":"2026-12-24T20:00:01Z","level":"info","msg":"서버 시작"}
        {"time":"2026-12-24T20:00:02Z","level":"warn","msg":"slow query","ms":812}
        {"time":"2026-12-24T20:00:03Z","level":"error","msg":"payment timeout","status":504}
        ERROR plain text line
        """)
        model.log?.selection = 3
        let view = try render(ContentView(model: model), name: "log")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.numberOfRows, 4)
    }

    func testRendersLogColumns() throws {
        let model = DocumentModel(text: """
        {"time":"2026-12-24T20:00:01Z","level":"info","msg":"서버 시작","http":{"status":200},"tags":["api","seoul"]}
        {"time":"2026-12-24T20:00:03Z","level":"error","msg":"payment timeout","http":{"status":504}}
        """)
        let log = try XCTUnwrap(model.log)
        log.levels = [.error, .fatal]
        for field in log.fields { log.setColumn(field, isShown: true) }
        let view = try render(ContentView(model: model), name: "log-columns")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.numberOfColumns, 6)
    }

    func testRendersPlainTextLog() throws {
        let model = DocumentModel(text: """
        2026-12-24 20:00:01,120 INFO  [main] 서버 시작
        2026-12-24 20:00:02,004 ERROR [worker-1] payment failed
        java.lang.IllegalStateException: timeout
        \tat com.example.Api.run(Api.java:41)
        2026-12-24 20:00:03,310 WARN  [worker-2] slow query
        """)
        let view = try render(ContentView(model: model), name: "log-text")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.numberOfRows, 5)
        XCTAssertEqual(model.log?.levelCounts, [.info: 1, .error: 1, .warning: 1])
    }

    func testRendersLogTimeRange() async throws {
        let model = DocumentModel(text: """
        2026-12-24 20:00:01,120 INFO  [main] 서버 시작
        2026-12-24 20:00:02,004 ERROR [worker-1] payment failed
        java.lang.IllegalStateException: timeout
        2026-12-24 20:00:03,310 WARN  [worker-2] slow query
        """)
        let log = try XCTUnwrap(model.log)
        log.startTime = "20:00:02"
        log.endTime = "20:00:02"
        await log.waitForFilter()
        log.conditionText = "@.status >"
        let view = try render(ContentView(model: model), name: "log-time-range")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.numberOfRows, 2)
    }

    func testRendersLogGroups() async throws {
        let lines = (0..<40).map { index -> String in
            let kinds = [
                "2026-12-24 20:00:\(10 + index) INFO GET /v1/items/\(index) 200 in \(index * 3)ms",
                "2026-12-24 20:00:\(10 + index) ERROR payment \(index * 7) failed after \(index)ms",
                "2026-12-24 20:00:\(10 + index) INFO GET /v1/orders/\(index) 200 in \(index * 5)ms"
            ]
            return kinds[index % 3]
        }
        let model = DocumentModel(text: lines.joined(separator: "\n"))
        let log = try XCTUnwrap(model.log)
        log.showsGroups = true
        await log.waitForSummaries()
        let view = try render(ContentView(model: model), name: "log-groups")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.numberOfRows, 3)
        log.showLines(of: try XCTUnwrap(log.groups.first))
        await log.waitForFilter()
        try render(ContentView(model: model), name: "log-group-lines")
    }

    func testRendersArrayTable() async throws {
        let model = DocumentModel(text: sample)
        model.mode = .table
        let table = try XCTUnwrap(model.table)
        await table.waitForTable()
        let view = try render(ContentView(model: model), name: "table")
        XCTAssertEqual(try XCTUnwrap(descendant(NSTableView.self, of: view)).numberOfRows, 2)
    }

    func testRendersDecodedValue() throws {
        let model = DocumentModel(text: #"{"created":1766692800250,"body":"{\"order\":7,\"items\":[1,2]}"}"#)
        model.tree?.selection = [1]
        XCTAssertEqual(model.tree?.selectedValue, .string(#"{"order":7,"items":[1,2]}"#))
        try render(ContentView(model: model), name: "decoded-value")
    }

    func testRendersImageInText() async throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        for x in 0..<120 {
            for y in 0..<80 { bitmap.setColor(NSColor(deviceRed: x < 60 ? 1 : 0, green: 0.4, blue: 0.8, alpha: 1), atX: x, y: y) }
        }
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let value = JSONValue.string("data:image/png;base64,\(data.base64EncodedString())")
        let text = try XCTUnwrap(ImageText(value))
        let found = await EmbeddedPicture.read(text)
        let picture = try XCTUnwrap(found)
        XCTAssertEqual([picture.width, picture.height], [120, 80])
        XCTAssertEqual(picture.data, data)
        let broken = try XCTUnwrap(ImageText(.string("iVBORw0KGgo" + String(repeating: "A", count: 45))))
        let unread = await EmbeddedPicture.read(broken)
        XCTAssertNil(unread)
        try render(ValuePreview(value: value).frame(width: 400), name: "image-in-text")
        try render(ValuePreview(value: .string("#ff8800")).frame(width: 400), name: "color-in-text")
    }

    func testRendersFieldValues() async throws {
        let lines = (0..<30).map { "{\"msg\":\"request\",\"status\":\([200, 200, 200, 404, 500][$0 % 5])}" }
        let log = try XCTUnwrap(DocumentModel(text: lines.joined(separator: "\n")).log)
        try render(LogFieldValuesView(log: log), name: "field-values")
    }

    func testRendersFieldTrend() async throws {
        let lines = (0..<60).map { "{\"time\":\"2026-12-26T20:00:\($0 < 10 ? "0" : "")\($0)Z\",\"ms\":\($0 * 7 % 50)}" }
        let log = try XCTUnwrap(DocumentModel(text: lines.joined(separator: "\n")).log)
        let found = await log.trend(of: LogField(path: ["ms"]))
        let trend = try XCTUnwrap(found)
        let view = LogFieldTrendView(trend: trend) { log.limitTime(to: $0...$0, of: trend.timeline) }
        XCTAssertEqual(view.caption, "2026-12-26 20:00:00Z to 2026-12-26 20:00:59Z")
        try render(view.frame(width: 320), name: "field-trend")
        view.onSelect(7)
        await log.waitForFilter()
        XCTAssertEqual(log.visibleEntries.map(\.id), [8])
    }

    func testRendersSizes() async throws {
        let model = DocumentModel(text: #"{"small":1,"list":[1,2,3],"text":"\#(String(repeating: "x", count: 2_000))"}"#)
        let tree = try XCTUnwrap(model.tree)
        XCTAssertEqual(tree.sizedPath, [])
        model.showInTree([1, 2])
        XCTAssertEqual(tree.sizedPath, [1])
        model.showInTree([1])
        XCTAssertEqual(tree.sizedPath, [1])
        let listSizes = await tree.sizes(at: [1])
        let list = try XCTUnwrap(listSizes)
        XCTAssertEqual(SizesView.summary(of: list), "7 bytes without spaces, 3 items")
        let allSizes = await tree.sizes(at: [])
        let all = try XCTUnwrap(allSizes)
        XCTAssertEqual(all.items.map(SizesView.name), ["text", "list (3)", "small"])
        try render(SizesView(tree: tree, path: []) { _ in }, name: "sizes")
    }

    func testRendersTabs() throws {
        let tabs = DocumentTabs()
        tabs.selected.text = sample
        tabs.add().text = "20:00:01 INFO ready"
        tabs.add()
        tabs.selectPrevious()
        try render(DocumentTabsView(tabs: tabs), name: "tabs")
    }

    func testRendersShortcuts() throws {
        let groups = ShortcutGroup.all
        let keys = groups.flatMap(\.entries).map(\.keys)
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(Set(groups.map(\.title)).count, groups.count)
        try render(ShortcutHelpView {}, name: "shortcuts")
    }

    func testRendersSettings() throws {
        let name = "JSONViewerTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let view = PreferencesView(preferences: Preferences(defaults: defaults), textSize: TextSize(defaults: defaults))
        XCTAssertGreaterThan(NSHostingView(rootView: view).fittingSize.height, 200)
        try render(view, name: "settings")
    }

    func testRendersTabSearch() async throws {
        let tabs = DocumentTabs()
        tabs.selected.text = sample
        tabs.add().text = "20:00:01 INFO name is ready"
        tabs.search.query = "name"
        tabs.search.search(in: tabs)
        await tabs.search.waitForSearch()
        XCTAssertFalse(tabs.search.found.isEmpty)
        try render(TabSearchView(search: tabs.search, tabs: tabs), name: "tab-search")
    }

    func testMeasuresTheNarrowestWindow() async throws {
        let log = """
        {"time":"2026-12-24T20:00:01Z","level":"info","msg":"one","status":200}
        {"time":"2026-12-24T20:00:02Z","level":"warn","msg":"two","status":404}
        {"time":"2026-12-24T20:00:03Z","level":"error","msg":"three","status":500}
        {"time":"2026-12-24T20:00:04Z","level":"debug","msg":"four","status":200}
        {"time":"2026-12-24T20:00:05Z","level":"trace","msg":"five","status":200}
        {"time":"2026-12-24T20:00:06Z","level":"fatal","msg":"six","status":500}
        """
        let searches = [RecentSearches.tree, .keywords, .conditions]
        for recent in searches { recent.add("timeout") }
        defer { for recent in searches { recent.clear() } }
        for (name, text, modes) in [("log", log, [ViewMode.tree, .raw]), ("json", sample, ViewMode.allCases)] {
            for mode in modes {
                let tabs = DocumentTabs()
                tabs.selected.text = text
                await tabs.selected.waitForParse()
                tabs.selected.mode = mode
                await tabs.selected.table?.waitForTable()
                if let lines = tabs.selected.log, let pattern = lines.linePattern(of: 1) {
                    lines.hide(pattern)
                    lines.toggleMark(of: 2)
                    await lines.waitForFilter()
                }
                if let tree = tabs.selected.tree, mode == .tree {
                    tree.searchText = "$..*"
                    await tree.waitForSearch()
                    XCTAssertFalse(tree.matches.isEmpty)
                }
                let size = narrowestSize(of: DocumentTabsView(tabs: tabs))
                print("[measured] \(name) in \(mode.rawValue) asks for \(size.width) points of 640")
                let window = NSWindow(
                    contentRect: NSRect(x: 100, y: 120, width: 640, height: 420),
                    styleMask: [.titled, .resizable],
                    backing: .buffered,
                    defer: false
                )
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: DocumentTabsView(tabs: tabs).frame(minWidth: 640, minHeight: 420))
                window.setContentSize(NSSize(width: 640, height: 420))
                window.orderFrontRegardless()
                EventPump.run(for: 0.3)
                let content = try XCTUnwrap(window.contentView)
                print("[measured] \(name) in \(mode.rawValue) window is \(content.frame.width) points wide")
                XCTAssertEqual(content.frame.width, 640, accuracy: 1, "\(name) in \(mode.rawValue)")
                for view in controls(in: content) {
                    let frame = view.convert(view.bounds, to: content)
                    print("[measured] \(name) in \(mode.rawValue) \(type(of: view)) \(frame.minX) to \(frame.maxX)")
                    XCTAssertGreaterThanOrEqual(frame.minX, -1, "\(type(of: view)) of \(name) in \(mode.rawValue)")
                    XCTAssertLessThanOrEqual(frame.maxX, 641, "\(type(of: view)) of \(name) in \(mode.rawValue)")
                }
                let frames = controls(in: content).filter { $0 is NSControl }.map { $0.convert($0.bounds, to: content) }
                for (position, frame) in frames.enumerated() {
                    for other in frames.dropFirst(position + 1) {
                        XCTAssertFalse(frame.insetBy(dx: 1, dy: 1).intersects(other), "\(name) in \(mode.rawValue): \(frame) and \(other)")
                    }
                }
                window.close()
            }
        }
        let logModel = try XCTUnwrap(DocumentModel(text: log).log)
        for entry in logModel.entries { logModel.toggleMark(of: entry.id) }
        let bar = narrowestSize(of: LogFilterBar(log: logModel, savedFilters: SavedFilters(), onExport: {}))
        print("[measured] log filter bar asks for \(bar.width) points of 640")
        XCTAssertLessThanOrEqual(bar.width, 640)
    }

    private func narrowestSize(of view: some View) -> NSSize {
        NSHostingController(rootView: view).sizeThatFits(in: NSSize(width: 640, height: 420))
    }

    private func controls(in view: NSView) -> [NSView] {
        view.subviews.flatMap { subview -> [NSView] in
            if subview.isHidden { return [] }
            if subview is NSScrollView || subview is NSControl { return [subview] }
            return (subview is NSSplitView ? [subview] : []) + controls(in: subview)
        }
    }

    func testKeepsLevelsOfALargeLogInANarrowWindow() {
        let entries = LogEntry.entries(from: NDJSONParser().parse("INFO ready"))
        let counts = Dictionary(uniqueKeysWithValues: LogLevel.allCases.map { ($0, 1_234_567) })
        let bar = LogFilterBar(log: LogModel(entries: entries, levelCounts: counts), savedFilters: SavedFilters(), onExport: {})
        let size = NSHostingController(rootView: bar).sizeThatFits(in: NSSize(width: 640, height: 420))
        XCTAssertLessThanOrEqual(size.width, 640)
    }

    func testRendersMergedLogs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let logs = ["api.log": "20:00:01 INFO 서버 시작\n20:00:04 ERROR payment timeout\n", "worker.log": "20:00:02 WARN slow job\n"]
        for (name, text) in logs { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        let model = DocumentModel()
        await model.open(folder.appendingPathComponent("api.log"))
        await model.merge(with: folder.appendingPathComponent("worker.log"))
        let view = try render(ContentView(model: model), name: "log-merged")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.tableColumns.map(\.title), ["Line", "File", "Level", "Time", "Message"])
        let cell = table.view(atColumn: 1, row: 1, makeIfNecessary: true) as? NSTableCellView
        XCTAssertEqual(cell?.textField?.stringValue, "worker.log")
        XCTAssertEqual(cell?.imageView?.contentTintColor, LogModel.color(ofSource: 1))
        model.log?.toggle(source: 0)
        await model.log?.waitForFilter()
        try render(ContentView(model: model), name: "log-merged-one-file")
    }

    func testRendersLogTimeline() async throws {
        let levels = ["INFO", "INFO", "DEBUG", "WARN", "INFO", "ERROR"]
        let lines = (0..<900).map { index in
            let minute = index * index / 16_000
            let level = (300..<420).contains(index) ? "ERROR" : levels[index % levels.count]
            return String(format: "2026-12-24 20:%02d:%02d %@ request %d", minute, index % 60, level, index)
        }
        let model = DocumentModel(text: lines.joined(separator: "\n"))
        let log = try XCTUnwrap(model.log)
        log.showsTimeline = true
        await log.waitForSummaries()
        XCTAssertGreaterThan(log.timeline?.bars.count ?? 0, 16)
        try render(ContentView(model: model), name: "log-timeline")
    }

    func testRendersDiff() async throws {
        let model = DocumentModel(text: sample)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(sample.replacingOccurrences(of: "12.5", with: "80").replacingOccurrences(of: "null", with: "\"지우\"").utf8)
            .write(to: url)
        await model.compare(with: url)
        let view = try render(ContentView(model: model), name: "diff")
        let table = try XCTUnwrap(descendant(NSTableView.self, of: view))
        XCTAssertEqual(table.numberOfRows, 2)
    }

    func testRendersLoading() throws {
        let model = DocumentModel(text: sample)
        let loading = FileLoading(url: URL(fileURLWithPath: "/logs/production-2026-12-24.json"))
        loading.fraction = 0.42
        model.loading = loading
        let view = try render(ContentView(model: model), name: "loading")
        XCTAssertNotNil(descendant(NSProgressIndicator.self, of: view))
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

    func testMarksErrorInRawText() throws {
        let model = DocumentModel(text: "{\n  \"a\": [1, 2\n}")
        model.revealError()
        let view = try render(ContentView(model: model), name: "raw-error")
        let textView = try XCTUnwrap(descendant(NSTextView.self, of: view))
        XCTAssertEqual(textView.selectedRange().location, 15)
        let marked = textView.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 15, effectiveRange: nil)
        XCTAssertNotNil(marked)
    }

    func testRendersRequestsOfABrowserRecording() async throws {
        let entry = #"{"time": 12, "request": {"method": "GET", "url": "https://example.com/a"}, "response": {"status": 500}}"#
        let tabs = DocumentTabs()
        tabs.openText("{\"log\": {\"entries\": [\(entry), \(entry)]}}")
        let model = tabs.selected
        await model.waitForParse()
        let recording = try XCTUnwrap(model.jsonValue.flatMap(BrowserRecording.init))
        XCTAssertEqual(RecordingBanner.summary(of: recording), "Browser recording: 2 requests, 2 failed")
        _ = try render(ContentView(model: model, tabs: tabs), name: "recording")
        tabs.openText(await RecordingBanner.text(of: recording), as: .table)
        await tabs.selected.waitForParse()
        XCTAssertEqual(tabs.selected.mode, .table)
        XCTAssertEqual(tabs.selected.jsonValue?[1]?["status"]?.scalarText, "500")
    }
}
