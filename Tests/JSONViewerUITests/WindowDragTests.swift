import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class WindowDragTests: XCTestCase {
    private let windowSize = NSSize(width: 760, height: 460)

    private func temporaryFile(_ name: String, _ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func openWindow(_ model: DocumentModel) -> NSWindow {
        NSApplication.shared.setActivationPolicy(.regular)
        let hosting = NSHostingView(
            rootView: ContentView(model: model).frame(width: windowSize.width, height: windowSize.height)
        )
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 300, y: 200), size: windowSize),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        pump(for: 0.4)
        return window
    }

    private func pump(for seconds: TimeInterval, until isDone: () -> Bool = { false }) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !isDone() {
            let event = NSApp.nextEvent(
                matching: .any,
                until: Date().addingTimeInterval(0.02),
                inMode: .default,
                dequeue: true
            )
            if let event { NSApp.sendEvent(event) }
        }
    }

    private func screenPoint(_ point: NSPoint) throws -> CGPoint {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        return CGPoint(x: point.x, y: screen.frame.height - point.y)
    }

    private func drag(_ url: URL, onto window: NSWindow, until isDone: () -> Bool) throws {
        let source = DragSourceView(url: url)
        let sourceWindow = NSWindow(
            contentRect: NSRect(x: 60, y: 200, width: 160, height: 160),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        sourceWindow.isReleasedWhenClosed = false
        sourceWindow.contentView = source
        sourceWindow.orderFrontRegardless()
        defer { sourceWindow.close() }
        NSApp.activate(ignoringOtherApps: true)
        pump(for: 0.3)
        let target = NSPoint(x: window.frame.midX, y: window.frame.midY)
        MouseDrag(from: try screenPoint(NSPoint(x: 140, y: 280)), to: try screenPoint(target)).start()
        pump(for: 8, until: isDone)
        XCTAssertTrue(source.didStartDrag)
    }

    override func setUp() async throws {
        guard CGPreflightPostEventAccess() else {
            throw XCTSkip("This Mac does not allow tests to post mouse events")
        }
    }

    private func assertDropOpensFile(from model: DocumentModel, _ name: String) throws {
        let window = openWindow(model)
        defer { window.close() }
        let url = try temporaryFile("dropped.json", #"{"dropped":true}"#)
        try drag(url, onto: window) { model.fileURL != nil }
        XCTAssertEqual(model.fileURL?.lastPathComponent, "dropped.json", name)
        XCTAssertEqual(model.text, #"{"dropped":true}"#, name)
    }

    func testDropsOnEmptyWindow() throws {
        try assertDropOpensFile(from: DocumentModel(), "empty")
    }

    func testDropsOnTree() throws {
        try assertDropOpensFile(from: DocumentModel(text: #"{"a":[1,2,3]}"#), "tree")
    }

    func testDropsOnLog() throws {
        try assertDropOpensFile(from: DocumentModel(text: "{\"a\":1}\n{\"a\":2}\n{\"a\":3}"), "log")
    }

    func testDropsOnFormattedText() throws {
        let model = DocumentModel(text: "[1,2]")
        model.mode = .formatted
        try assertDropOpensFile(from: model, "formatted")
    }

    func testDropsOnRawText() throws {
        let model = DocumentModel(text: "[1,2]")
        model.mode = .raw
        try assertDropOpensFile(from: model, "raw")
    }

    func testDropsOnDiffComparesFiles() throws {
        let model = DocumentModel(text: #"{"dropped":false}"#)
        model.mode = .diff
        let window = openWindow(model)
        defer { window.close() }
        try drag(try temporaryFile("other.json", #"{"dropped":true}"#), onto: window) { model.comparison != nil }
        XCTAssertEqual(model.comparison?.title, "other.json")
        XCTAssertNil(model.fileURL)
    }
}

private final class DragSourceView: NSView, NSDraggingSource {
    private let url: URL
    private(set) var didStartDrag = false

    init(url: URL) {
        self.url = url
        super.init(frame: NSRect(x: 0, y: 0, width: 160, height: 160))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag else { return }
        didStartDrag = true
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(NSRect(x: 60, y: 60, width: 32, height: 32), contents: NSImage(size: NSSize(width: 32, height: 32)))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}

private struct MouseDrag: Sendable {
    let from: CGPoint
    let to: CGPoint

    func start() {
        Thread.detachNewThread { run() }
    }

    private func run() {
        post(.mouseMoved, at: from)
        Thread.sleep(forTimeInterval: 0.1)
        post(.leftMouseDown, at: from)
        Thread.sleep(forTimeInterval: 0.1)
        let steps = 25
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            post(.leftMouseDragged, at: CGPoint(
                x: from.x + (to.x - from.x) * progress,
                y: from.y + (to.y - from.y) * progress
            ))
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.3)
        post(.leftMouseUp, at: to)
    }

    private func post(_ type: CGEventType, at point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }
}
