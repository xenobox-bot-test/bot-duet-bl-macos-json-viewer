import AppKit
import JSONViewerCore
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class FileLoadingTests: XCTestCase {
    private func temporaryFile(_ name: String, _ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func numbers(_ count: Int) -> String {
        "[" + (0..<count).map { "\"값 \($0)\"" }.joined(separator: ",\n") + "]"
    }

    private func startOpening(_ url: URL, in model: DocumentModel) async -> Task<Void, Never> {
        let previous = model.loading
        let task = Task { await model.open(url) }
        while model.loading === previous { await Task.yield() }
        return task
    }

    func testReportsProgressWhileReading() throws {
        let url = try temporaryFile("large.json", numbers(200_000))
        let reported = Reported()
        let file = try LoadedFile(url: url) { reported.append($0) }
        let values = reported.values
        XCTAssertGreaterThan(values.count, 3)
        XCTAssertEqual(values, values.sorted())
        XCTAssertEqual(values.last, 1)
        XCTAssertTrue(values.contains { $0 > 0.2 && $0 < 0.95 })
        XCTAssertEqual(file.content.value?.childCount, 200_000)
    }

    func testOpensCommaSeparatedFileAsTable() async throws {
        let model = DocumentModel()
        let url = try temporaryFile("users.csv", "name,age\nKim,31\nLee,27\n")
        await model.open(url)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.mode, .table)
        XCTAssertEqual(model.jsonValue?[1]?["age"], .number(JSONNumber(literal: "27")))
        model.mode = .tree
        await model.open(url)
        XCTAssertEqual(model.mode, .tree)
    }

    func testOpensYAMLAsTreeAndComparesItWithJSON() async throws {
        let model = DocumentModel()
        await model.open(try temporaryFile("deploy.yaml", "name: api\nports:\n  - 80\n  - 443\n"))
        XCTAssertNil(model.error)
        XCTAssertEqual(model.mode, .tree)
        XCTAssertEqual(model.jsonValue?["ports"]?[1], .number(JSONNumber(literal: "443")))
        XCTAssertFalse(model.canShowInRaw)
        await model.compare(with: try temporaryFile("deploy.json", #"{"name":"api","ports":[80,8443]}"#))
        XCTAssertEqual(model.comparison?.diff.changes.map(\.location.description), ["$.ports[1]"])
        model.text = "name: api\n  bad: 1\n"
        await model.waitForParse()
        XCTAssertEqual(model.error?.line, 2)
        XCTAssertEqual(model.error?.column, 3)
    }

    func testOpensTOMLAsTree() async throws {
        let model = DocumentModel()
        await model.open(try temporaryFile("Cargo.toml", "[package]\nname = \"api\"\n\n[[bin]]\nname = \"a\"\n"))
        XCTAssertNil(model.error)
        XCTAssertEqual(model.mode, .tree)
        XCTAssertEqual(model.jsonValue?["bin"]?[0]?["name"], .string("a"))
        XCTAssertFalse(model.canShowInRaw)
        model.text = "[package]\nname = \"api\"\nname = 1\n"
        await model.waitForParse()
        XCTAssertEqual(model.error?.reason, .repeatedKey("name"))
        XCTAssertEqual(model.error?.line, 3)
    }

    func testOpensSettingsAsTree() async throws {
        let model = DocumentModel()
        await model.open(try temporaryFile("app.ini", "[db]\nhost = localhost\n"))
        XCTAssertNil(model.error)
        XCTAssertEqual(model.mode, .tree)
        XCTAssertEqual(model.jsonValue?["db"]?["host"], .string("localhost"))
        XCTAssertFalse(model.canShowInRaw)
        model.text = "[db]\nhost = remote\n"
        await model.waitForParse()
        XCTAssertEqual(model.jsonValue?["db"]?["host"], .string("remote"))
    }

    func testOpensXMLAsTreeAndTable() async throws {
        let model = DocumentModel()
        let cases = "<testcase name=\"a\" time=\"0.5\"/>\n<testcase name=\"b\" time=\"1.25\"/>\n"
        await model.open(try temporaryFile("report.xml", "<?xml version=\"1.0\"?>\n<testsuite tests=\"2\">\n\(cases)</testsuite>\n"))
        XCTAssertNil(model.error)
        XCTAssertEqual(model.mode, .tree)
        XCTAssertEqual(model.jsonValue?["testsuite"]?["testcase"]?[1]?["@time"], .number(JSONNumber(literal: "1.25")))
        XCTAssertFalse(model.canShowInRaw)
        model.text = "<testsuite>\n<testcase>\n</testsuite>\n"
        await model.waitForParse()
        XCTAssertEqual(model.error?.reason, .invalidXML)
        XCTAssertEqual(model.error?.line, 3)
    }

    func testOpensBinaryPropertyList() async throws {
        let content: [String: Any] = ["CFBundleName": "Viewer", "Count": 3, "On": true, "List": ["a", 1.5]]
        let data = try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0)
        let url = try temporaryFile("Info.plist", "")
        try data.write(to: url)
        let model = DocumentModel()
        await model.open(url)
        XCTAssertNil(model.error)
        XCTAssertEqual(
            model.jsonValue,
            try JSONParser().parse(#"{"CFBundleName":"Viewer","Count":3,"List":["a",1.5],"On":true}"#)
        )
        XCTAssertTrue(model.text.contains("<key>CFBundleName</key>"))
        XCTAssertFalse(model.canSaveInPlace)
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    func testShowsProgressOfTheModel() async throws {
        let model = DocumentModel()
        let task = await startOpening(try temporaryFile("large.json", numbers(200_000)), in: model)
        let loading = try XCTUnwrap(model.loading)
        XCTAssertEqual(loading.name, "large.json")
        await task.value
        XCTAssertEqual(loading.fraction, 1)
        XCTAssertNil(model.loading)
        XCTAssertEqual(model.jsonValue?.childCount, 200_000)
    }

    func testCancelKeepsTheOpenDocument() async throws {
        let model = DocumentModel()
        await model.open(try temporaryFile("first.log", "INFO one\n"))
        model.startFollowing()
        let task = await startOpening(try temporaryFile("large.json", numbers(200_000)), in: model)
        model.cancelLoading()
        XCTAssertNil(model.loading)
        await task.value
        XCTAssertEqual(model.title, "first.log")
        XCTAssertEqual(model.text, "INFO one\n")
        XCTAssertEqual(model.log?.entries.count, 1)
        XCTAssertTrue(model.isFollowing)
        XCTAssertNil(model.fileError)
        model.stopFollowing()
    }

    func testCancelStopsReadingEarly() async throws {
        let loading = FileLoading(url: try temporaryFile("large.json", numbers(200_000)))
        let task = Task { try await loading.file() }
        await Task.yield()
        loading.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertLessThan(loading.fraction, 1)
    }

    func testLatestFileWins() async throws {
        let model = DocumentModel()
        let first = await startOpening(try temporaryFile("large.json", numbers(200_000)), in: model)
        let second = await startOpening(try temporaryFile("small.json", "[1]"), in: model)
        await first.value
        await second.value
        XCTAssertEqual(model.title, "small.json")
        XCTAssertEqual(model.text, "[1]")
        XCTAssertNil(model.loading)
    }

    func testEscapeCancelsLoading() throws {
        try XCTSkipUnless(CGPreflightPostEventAccess(), "This Mac does not allow tests to post key events")
        let model = DocumentModel(text: "[1]")
        let loading = FileLoading(url: URL(fileURLWithPath: "/large.json"))
        loading.fraction = 0.4
        model.loading = loading
        let window = makeWindow(model)
        defer { window.close() }
        EventPump.run(for: 0.6)
        for isDown in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: isDown)?.post(tap: .cghidEventTap)
        }
        EventPump.run(for: 5) { model.loading == nil }
        XCTAssertNil(model.loading)
        XCTAssertNotNil(model.tree)
    }

    func testLongTextAppearsInPartsAndBecomesEditable() throws {
        let model = DocumentModel(text: numbers(60_000))
        model.mode = .raw
        let window = makeWindow(model)
        defer { window.close() }
        let textView = try XCTUnwrap(textView(in: window.contentView))
        let length = model.text.utf16.count
        XCTAssertGreaterThan(model.text.utf8.count, 2 * CodeTextView.Coordinator.chunkLength)
        EventPump.run(for: 10) { textView.isEditable }
        XCTAssertTrue(textView.isEditable)
        XCTAssertEqual(textView.textStorage?.length, length)
        XCTAssertEqual(textView.string, model.text)
        XCTAssertEqual(textView.visibleRect.origin.y, 0)
    }

    func testColorsTextThatBecomesVisibleWhenTheViewGrows() throws {
        _ = NSApplication.shared
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        scrollView.documentView = textView
        let coordinator = CodeTextView.Coordinator()
        coordinator.attach(to: scrollView, textView: textView)
        coordinator.display(TextBuffer(numbers(20)))
        coordinator.scheduleHighlight()
        func isColored(_ text: String) -> Bool {
            let location = (textView.string as NSString).range(of: text).location
            return layoutManager.temporaryAttribute(
                .foregroundColor, atCharacterIndex: location, effectiveRange: nil
            ) != nil
        }
        EventPump.run(for: 5) { isColored("값 0") }
        XCTAssertTrue(isColored("값 0"))
        XCTAssertFalse(isColored("값 18"))
        scrollView.setFrameSize(NSSize(width: 300, height: 600))
        EventPump.run(for: 5) { isColored("값 18") }
        XCTAssertTrue(isColored("값 18"))
    }

    func testTailChangesWhileLongTextIsAppearing() {
        _ = NSApplication.shared
        let textView = NSTextView()
        let scrollView = NSScrollView()
        scrollView.documentView = textView
        let coordinator = CodeTextView.Coordinator()
        coordinator.attach(to: scrollView, textView: textView)
        coordinator.onEdit = { _ in }
        let buffer = TextBuffer(numbers(60_000) + "\n끝")
        coordinator.display(buffer)
        XCTAssertFalse(textView.isEditable)
        XCTAssertLessThan(textView.string.utf8.count, buffer.text.utf8.count)
        buffer.replaceTail(after: buffer.text.utf8.count - "끝".utf8.count, with: "새 끝\n더 긴 줄")
        coordinator.display(buffer)
        buffer.replaceTail(after: "[\"값 0\",\n".utf8.count, with: "짧은 끝")
        coordinator.display(buffer)
        EventPump.run(for: 10) { textView.isEditable }
        XCTAssertEqual(textView.string, buffer.text)
        buffer.replace(with: numbers(60_000))
        coordinator.display(buffer)
        buffer.replaceTail(after: buffer.text.utf8.count, with: "\n이어진 줄")
        coordinator.display(buffer)
        EventPump.run(for: 10) { textView.isEditable }
        XCTAssertEqual(textView.string, buffer.text)
    }

    private func textView(in view: NSView?) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        return view?.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    private func makeWindow(_ model: DocumentModel) -> NSWindow {
        NSApplication.shared.setActivationPolicy(.regular)
        let size = NSSize(width: 700, height: 400)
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
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        return window
    }
}

final class Reported: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []

    var values: [Double] {
        lock.withLock { stored }
    }

    func append(_ value: Double) {
        lock.withLock { stored.append(value) }
    }
}
