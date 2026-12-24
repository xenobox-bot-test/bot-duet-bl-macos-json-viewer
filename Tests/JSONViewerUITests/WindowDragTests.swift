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

    private func dropDestination(at point: NSPoint, in window: NSWindow, for pasteboard: NSPasteboard) -> NSView? {
        var candidate = window.contentView?.hitTest(point)
        while let view = candidate {
            let types = view.registeredDraggedTypes.map(\.rawValue)
            if !types.isEmpty, pasteboard.canReadItem(withDataConformingToTypes: types) { return view }
            candidate = view.superview
        }
        return nil
    }

    private func drop(_ url: URL, on window: NSWindow) throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([url as NSURL]))
        let point = NSPoint(x: windowSize.width / 2, y: windowSize.height / 2)
        let destination = try XCTUnwrap(dropDestination(at: point, in: window, for: pasteboard))
        print("[drag] destination \(type(of: destination))")
        let drag = FileDrag(pasteboard: pasteboard, location: point, window: window)
        let entered = destination.draggingEntered(drag)
        XCTAssertFalse(entered.isEmpty)
        XCTAssertFalse(destination.draggingUpdated(drag).isEmpty)
        XCTAssertTrue(destination.prepareForDragOperation(drag))
        XCTAssertTrue(destination.performDragOperation(drag))
        destination.concludeDragOperation(drag)
    }

    private func assertDropOpensFile(from model: DocumentModel, _ name: String) throws {
        let window = openWindow(model)
        defer { window.close() }
        let url = try temporaryFile("dropped.json", #"{"dropped":true}"#)
        try drop(url, on: window)
        pump(for: 5) { model.fileURL != nil }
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
        try drop(try temporaryFile("other.json", #"{"dropped":true}"#), on: window)
        pump(for: 5) { model.comparison != nil }
        XCTAssertEqual(model.comparison?.title, "other.json")
        XCTAssertNil(model.fileURL)
    }

    func testDragsFileWithMouse() throws {
        let canPost = CGPreflightPostEventAccess()
        print("[drag] mouse events allowed: \(canPost)")
        guard canPost else { throw XCTSkip("This Mac does not allow tests to post mouse events") }
        let model = DocumentModel()
        let window = openWindow(model)
        defer { window.close() }
        let source = DragSourceView(url: try temporaryFile("mouse.json", "[1,2,3]"))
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
        pump(for: 0.5)
        MouseDrag(from: try screenPoint(140, 280), to: try screenPoint(680, 430)).start()
        pump(for: 8) { model.fileURL != nil }
        print("[drag] mouse drag started: \(source.didStartDrag)")
        XCTAssertTrue(source.didStartDrag)
        XCTAssertEqual(model.fileURL?.lastPathComponent, "mouse.json")
        XCTAssertEqual(model.tree?.outline.rows.count, 4)
    }

    private func screenPoint(_ x: CGFloat, _ y: CGFloat) throws -> CGPoint {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        return CGPoint(x: x, y: screen.frame.height - y)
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
        Thread.sleep(forTimeInterval: 0.2)
        post(.leftMouseDown, at: from)
        Thread.sleep(forTimeInterval: 0.2)
        let steps = 40
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            post(.leftMouseDragged, at: CGPoint(
                x: from.x + (to.x - from.x) * progress,
                y: from.y + (to.y - from.y) * progress
            ))
            Thread.sleep(forTimeInterval: 0.03)
        }
        Thread.sleep(forTimeInterval: 0.5)
        post(.leftMouseUp, at: to)
    }

    private func post(_ type: CGEventType, at point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }
}

@MainActor
private final class FileDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow?
    let draggingSourceOperationMask: NSDragOperation = [.copy, .link, .generic]
    let draggedImage: NSImage? = nil
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1

    var draggedImageLocation: NSPoint {
        draggingLocation
    }

    init(pasteboard: NSPasteboard, location: NSPoint, window: NSWindow) {
        draggingPasteboard = pasteboard
        draggingLocation = location
        draggingDestinationWindow = window
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}

    func resetSpringLoading() {}

    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions,
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
