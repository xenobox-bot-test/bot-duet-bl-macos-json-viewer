import AppKit
import ApplicationServices
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class FinderDragTests: XCTestCase {
    private let windowSize = NSSize(width: 520, height: 380)

    func testOpensFileDraggedFromFinder() throws {
        let canPost = CGPreflightPostEventAccess()
        let canInspect = AXIsProcessTrusted()
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        let screen = try XCTUnwrap(NSScreen.screens.first).frame
        print("[drag] finder running: \(finder != nil), mouse events allowed: \(canPost), window inspection allowed: \(canInspect), screen: \(Int(screen.width))x\(Int(screen.height))")
        guard canPost else { throw XCTSkip("This Mac does not allow tests to post mouse events") }
        guard canInspect else { throw XCTSkip("This Mac does not allow tests to look inside Finder windows") }
        guard let finder else { throw XCTSkip("Finder is not running on this Mac") }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("JSONViewer \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("from-finder.json")
        try Data(#"{"source":"finder"}"#.utf8).write(to: file)

        NSApplication.shared.setActivationPolicy(.regular)
        NSWorkspace.shared.activateFileViewerSelecting([file])
        let browser = FinderBrowser(processIdentifier: finder.processIdentifier)
        var finderWindow: AXUIElement?
        EventPump.run(for: 10) {
            finderWindow = browser.window(titled: folder.lastPathComponent)
            return finderWindow != nil
        }
        let window = try XCTUnwrap(finderWindow, "Finder windows: \(browser.windowTitles)")
        defer { browser.close(window) }
        browser.move(window, to: CGRect(x: 20, y: 60, width: 520, height: 420))

        var icon: CGRect?
        EventPump.run(for: 10) {
            icon = browser.frame(ofItemNamed: file.lastPathComponent, in: window)
            return icon != nil
        }
        let source = try XCTUnwrap(icon, "Finder window contents: \(browser.outline(of: window))")
        print("[drag] finder item frame: \(source)")

        let model = DocumentModel()
        let target = openWindow(model, on: screen)
        defer { target.close() }
        EventPump.run(for: 0.5)
        MouseDrag(
            from: CGPoint(x: source.midX, y: source.midY),
            to: try EventPump.screenPoint(NSPoint(x: target.frame.midX, y: target.frame.midY))
        ).start()
        EventPump.run(for: 10) { model.fileURL != nil }
        XCTAssertEqual(model.fileURL?.lastPathComponent, "from-finder.json")
        XCTAssertEqual(model.text, #"{"source":"finder"}"#)
        print("[drag] file opened from finder: \(model.fileURL != nil)")
    }

    private func openWindow(_ model: DocumentModel, on screen: NSRect) -> NSWindow {
        let origin = NSPoint(
            x: screen.maxX - windowSize.width - 20,
            y: screen.maxY - windowSize.height - 120
        )
        let window = NSWindow(
            contentRect: NSRect(origin: origin, size: windowSize),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.contentView = NSHostingView(
            rootView: ContentView(model: model).frame(width: windowSize.width, height: windowSize.height)
        )
        window.orderFrontRegardless()
        return window
    }
}

private struct FinderBrowser {
    private static let maximumDepth = 14

    private let application: AXUIElement

    init(processIdentifier: pid_t) {
        application = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(application, 2)
    }

    private var windows: [AXUIElement] {
        attribute(kAXWindowsAttribute, of: application) as? [AXUIElement] ?? []
    }

    var windowTitles: [String] {
        windows.map { attribute(kAXTitleAttribute, of: $0) as? String ?? "?" }
    }

    func window(titled title: String) -> AXUIElement? {
        windows.first { attribute(kAXTitleAttribute, of: $0) as? String == title }
    }

    func move(_ window: AXUIElement, to frame: CGRect) {
        var origin = frame.origin
        var size = frame.size
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
    }

    func close(_ window: AXUIElement) {
        guard let button = attribute(kAXCloseButtonAttribute, of: window) else { return }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }

    func frame(ofItemNamed name: String, in window: AXUIElement) -> CGRect? {
        item(named: name, in: window, depth: 0).flatMap(frame(of:))
    }

    func outline(of element: AXUIElement, depth: Int = 0) -> String {
        let role = attribute(kAXRoleAttribute, of: element) as? String ?? "?"
        let line = String(repeating: " ", count: depth) + role + " " + names(of: element).joined(separator: "|")
        guard depth < FinderBrowser.maximumDepth else { return line }
        return ([line] + children(of: element).map { outline(of: $0, depth: depth + 1) }).joined(separator: "\n")
    }

    private func item(named name: String, in element: AXUIElement, depth: Int) -> AXUIElement? {
        if names(of: element).contains(name) { return element }
        guard depth < FinderBrowser.maximumDepth else { return nil }
        for child in children(of: element) {
            if let match = item(named: name, in: child, depth: depth + 1) { return match }
        }
        return nil
    }

    private func names(of element: AXUIElement) -> [String] {
        ["AXFilename", kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap {
            attribute($0, of: element) as? String
        }
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: element),
              let extent = attribute(kAXSizeAttribute, of: element) else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(extent as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
}
