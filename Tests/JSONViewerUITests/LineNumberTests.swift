import AppKit
import SwiftUI
import XCTest
@testable import JSONViewerUI

@MainActor
final class LineNumberTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.close() }
        windows = []
    }

    private func show(_ view: some View) throws -> (window: NSWindow, textView: NSTextView, ruler: LineNumberView) {
        _ = NSApplication.shared
        let size = NSSize(width: 620, height: 320)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 120), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        window.makeKeyAndOrderFront(nil)
        windows.append(window)
        EventPump.run(for: 0.3)
        let scrollView = try XCTUnwrap(scrollView(in: window.contentView))
        return (
            window,
            try XCTUnwrap(scrollView.documentView as? NSTextView),
            try XCTUnwrap((scrollView.superview as? NumberedTextView)?.lineNumbers)
        )
    }

    private func scrollView(in view: NSView?) -> NSScrollView? {
        if let scrollView = view as? NSScrollView, scrollView.documentView is NSTextView { return scrollView }
        return view?.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
    }

    private func codeView(_ buffer: TextBuffer, onEdit: ((String) -> Void)? = nil) -> some View {
        CodeTextView(buffer: buffer, revision: buffer.revision, onEdit: onEdit)
    }

    private func line(under label: LineNumberView.Label, ruler: LineNumberView, in textView: NSTextView) -> String {
        let point = textView.convert(NSPoint(x: 0, y: label.top + label.height / 2), from: ruler)
        let index = textView.characterIndexForInsertion(at: NSPoint(x: 7, y: point.y))
        let content = textView.string as NSString
        return content.substring(with: content.lineRange(for: NSRange(location: index, length: 0)))
            .trimmingCharacters(in: .newlines)
    }

    func testNumbersStandBesideTheirLines() throws {
        let text = (1...3_000).map { "line \($0)" }.joined(separator: "\n")
        let (_, textView, ruler) = try show(codeView(TextBuffer(text)))
        for location in [0, text.utf16.count / 2, text.utf16.count] {
            textView.scrollRangeToVisible(NSRange(location: location, length: 0))
            EventPump.run(for: 0.3)
            let labels = ruler.visibleLabels()
            XCTAssertGreaterThan(labels.count, 10)
            XCTAssertEqual(labels.map(\.line), Array(labels[0].line..<(labels[0].line + labels.count)))
            for label in labels.dropFirst().dropLast() {
                XCTAssertEqual(line(under: label, ruler: ruler, in: textView), "line \(label.line)")
            }
        }
        XCTAssertEqual(ruler.visibleLabels().last?.line, 3_000)
        XCTAssertGreaterThan(ruler.frame.width, 20)
        XCTAssertEqual(ruler.frame.maxX, textView.enclosingScrollView?.frame.minX)
    }

    func testOffersToReplaceText() throws {
        let buffer = TextBuffer("one two one")
        let (_, textView, _) = try show(codeView(buffer, onEdit: { buffer.replace(with: $0) }))
        let coordinator = try XCTUnwrap(textView.delegate as? CodeTextView.Coordinator)
        let scrollView = try XCTUnwrap(textView.enclosingScrollView)
        coordinator.find(FindRequest(number: 1, action: .showFindInterface))
        EventPump.run(for: 0.6)
        XCTAssertTrue(scrollView.isFindBarVisible)
        let height = try XCTUnwrap(scrollView.findBarView).frame.height
        coordinator.find(FindRequest(number: 2, action: .showReplaceInterface))
        EventPump.run(for: 0.6)
        XCTAssertTrue(scrollView.isFindBarVisible)
        XCTAssertGreaterThan(try XCTUnwrap(scrollView.findBarView).frame.height, height)
    }

    func testNumbersFollowEditsAndUndo() throws {
        let buffer = TextBuffer("a\nb\nc")
        let (_, textView, ruler) = try show(codeView(buffer, onEdit: { buffer.replace(with: $0) }))
        XCTAssertEqual(ruler.visibleLabels().map(\.line), [1, 2, 3])
        textView.insertText("x\ny\n", replacementRange: NSRange(location: 2, length: 0))
        EventPump.run(for: 0.2)
        XCTAssertEqual(textView.string, "a\nx\ny\nb\nc")
        XCTAssertEqual(ruler.visibleLabels().map(\.line), [1, 2, 3, 4, 5])
        textView.undoManager?.undo()
        EventPump.run(for: 0.2)
        XCTAssertEqual(textView.string, "a\nb\nc")
        XCTAssertEqual(ruler.visibleLabels().map(\.line), [1, 2, 3])
        textView.insertText("\n", replacementRange: NSRange(location: 5, length: 0))
        EventPump.run(for: 0.2)
        XCTAssertEqual(ruler.visibleLabels().map(\.line), [1, 2, 3, 4])
    }

    func testGoesToLineOfTextInChunks() throws {
        let text = (1...200_000).map { "line \($0)" }.joined(separator: "\n")
        let buffer = TextBuffer(text)
        let (window, textView, ruler) = try show(codeView(buffer))
        EventPump.run(for: 10) { textView.string.utf16.count == text.utf16.count }
        var request = LineRequest()
        for line in [150_000, 3, 200_000] {
            request.ask(for: line)
            let coordinator = try XCTUnwrap(textView.delegate as? CodeTextView.Coordinator)
            coordinator.goTo(request)
            EventPump.run(for: 0.4)
            XCTAssertEqual((textView.string as NSString).substring(with: textView.selectedRange()), "line \(line)")
            let label = try XCTUnwrap(ruler.visibleLabels().first { $0.line == line })
            XCTAssertEqual(self.line(under: label, ruler: ruler, in: textView), "line \(line)")
        }
        XCTAssertTrue(window.firstResponder === textView)
    }

    func testWrapsLongLines() throws {
        let long = (1...60).map { "word\($0)" }.joined(separator: " ")
        let text = (1...300).map { $0 % 2 == 0 ? long : "line \($0)" }.joined(separator: "\n")
        let (window, textView, ruler) = try show(codeView(TextBuffer(text)))
        let coordinator = try XCTUnwrap(textView.delegate as? CodeTextView.Coordinator)
        let clipView = try XCTUnwrap(textView.enclosingScrollView?.contentView)
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        XCTAssertGreaterThan(textView.frame.width, 1_000)
        let line = NSRange(location: (text as NSString).range(of: "line 201").location, length: 0)
        textView.scrollRangeToVisible(line)
        EventPump.run(for: 0.3)
        let first = try XCTUnwrap(ruler.visibleLabels().first { $0.top >= 0 }?.line)
        coordinator.wrapLines(true)
        EventPump.run(for: 0.3)
        XCTAssertEqual(textView.frame.width, clipView.bounds.width, accuracy: 1)
        let wrapped = ruler.visibleLabels()
        XCTAssertGreaterThan(wrapped.count, 1)
        XCTAssertLessThan(wrapped.count, 10)
        XCTAssertEqual(try XCTUnwrap(wrapped.first?.line), first, accuracy: 1)
        for label in wrapped where label.line % 2 == 1 && label.top > 0 && label.top + label.height < ruler.bounds.height {
            XCTAssertEqual(self.line(under: label, ruler: ruler, in: textView), "line \(label.line)")
        }
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: 3_000))
        var fragments = 0
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: 0, length: 1_000), actualCharacterRange: nil)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
            fragments += 1
            XCTAssertLessThanOrEqual(used.width, clipView.bounds.width)
        }
        XCTAssertGreaterThan(fragments, 5)
        window.setContentSize(NSSize(width: 620, height: 400))
        coordinator.wrapLines(false)
        EventPump.run(for: 0.3)
        XCTAssertGreaterThan(textView.frame.width, 1_000)
        XCTAssertEqual(layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).minY, 0)
    }

    func testReadsLineNumber() {
        XCTAssertEqual(GoToLineButton.line(in: " 1,204 "), 1_204)
        XCTAssertNil(GoToLineButton.line(in: "0"))
        XCTAssertNil(GoToLineButton.line(in: "ten"))
        XCTAssertNil(GoToLineButton.line(in: ""))
    }
}
