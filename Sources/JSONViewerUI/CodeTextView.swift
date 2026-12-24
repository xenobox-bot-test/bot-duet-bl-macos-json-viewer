import AppKit
import JSONViewerCore
import SwiftUI

final class FileDroppingTextView: NSTextView {
    var onFileDrop: (URL) -> Void = { _ in }
    var onFileDropTargeted: (Bool) -> Void = { _ in }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL]
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard droppedFile(in: sender) != nil else { return super.draggingEntered(sender) }
        onFileDropTargeted(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFile(in: sender) == nil ? super.draggingUpdated(sender) : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onFileDropTargeted(false)
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        droppedFile(in: sender) != nil || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let file = droppedFile(in: sender) else { return super.performDragOperation(sender) }
        onFileDropTargeted(false)
        onFileDrop(file)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender, droppedFile(in: sender) != nil { return }
        super.concludeDragOperation(sender)
    }

    private func droppedFile(in sender: NSDraggingInfo) -> URL? {
        sender.draggingPasteboard
            .readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?
            .first as? URL
    }
}

struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool
    var errorRange: Range<Int>?
    var errorFocusRequest = 0
    var onFileDrop: (URL) -> Void = { _ in }
    var onFileDropTargeted: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = CodeTextView.makeTextView()
        textView.delegate = context.coordinator
        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        context.coordinator.attach(to: scrollView, textView: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let textView = scrollView.documentView as? FileDroppingTextView else { return }
        textView.isEditable = isEditable
        textView.onFileDrop = onFileDrop
        textView.onFileDropTargeted = onFileDropTargeted
        if textView.string != text {
            textView.string = text
            textView.scrollToBeginningOfDocument(nil)
        }
        context.coordinator.mark(errorRange.map { NSRange($0) }, focusRequest: errorFocusRequest)
        context.coordinator.scheduleHighlight()
    }

    private static func makeTextView() -> NSTextView {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let unbounded = CGFloat.greatestFiniteMagnitude
        let container = NSTextContainer(size: NSSize(width: unbounded, height: unbounded))
        container.widthTracksTextView = false
        layoutManager.addTextContainer(container)
        let textView = FileDroppingTextView(frame: .zero, textContainer: container)
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: unbounded, height: unbounded)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.textContainerInset = NSSize(width: 6, height: 8)
        return textView
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        static let maximumLineExpansion = 100_000

        var text: Binding<String>
        private weak var textView: NSTextView?
        private var isHighlightScheduled = false
        private var handledFocusRequest = 0

        init(text: Binding<String>) {
            self.text = text
        }

        func attach(to scrollView: NSScrollView, textView: NSTextView) {
            self.textView = textView
            scrollView.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(visibleBoundsDidChange),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            text.wrappedValue = textView.string
            scheduleHighlight()
        }

        func mark(_ range: NSRange?, focusRequest: Int) {
            guard let textView, let layoutManager = textView.layoutManager else { return }
            let length = (textView.string as NSString).length
            layoutManager.removeTemporaryAttribute(
                .backgroundColor,
                forCharacterRange: NSRange(location: 0, length: length)
            )
            guard let range, NSMaxRange(range) <= length else { return }
            layoutManager.addTemporaryAttribute(
                .backgroundColor,
                value: NSColor.systemRed.withAlphaComponent(0.35),
                forCharacterRange: range
            )
            guard focusRequest > handledFocusRequest else { return }
            handledFocusRequest = focusRequest
            textView.setSelectedRange(NSRange(location: range.location, length: 0))
            textView.scrollRangeToVisible(range)
            RunLoop.main.perform(inModes: [.common]) { [weak textView] in
                MainActor.assumeIsolated {
                    guard let textView else { return }
                    textView.window?.makeFirstResponder(textView)
                }
            }
        }

        @objc private func visibleBoundsDidChange() {
            scheduleHighlight()
        }

        func scheduleHighlight() {
            guard !isHighlightScheduled else { return }
            isHighlightScheduled = true
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    self?.isHighlightScheduled = false
                    self?.highlightVisibleText()
                }
            }
        }

        private func highlightVisibleText() {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let container = textView.textContainer else { return }
            let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
            let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let content = textView.string as NSString
            let lines = content.lineRange(for: visible)
            let range = lines.length <= visible.length + Self.maximumLineExpansion ? lines : visible
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            for token in SyntaxTokenizer.tokens(in: content.substring(with: range)) {
                layoutManager.addTemporaryAttribute(
                    .foregroundColor,
                    value: SyntaxPalette.color(for: token.kind),
                    forCharacterRange: NSRange(
                        location: range.location + token.range.lowerBound,
                        length: token.range.count
                    )
                )
            }
        }
    }
}
