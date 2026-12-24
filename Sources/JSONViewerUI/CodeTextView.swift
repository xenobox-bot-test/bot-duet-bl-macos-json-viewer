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
    let buffer: TextBuffer
    let revision: Int
    var onEdit: ((String) -> Void)?
    var errorRange: Range<Int>?
    var errorFocusRequest = 0
    var onFileDrop: (URL) -> Void = { _ in }
    var onFileDropTargeted: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator()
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
        context.coordinator.onEdit = onEdit
        guard let textView = scrollView.documentView as? FileDroppingTextView else { return }
        textView.isEditable = onEdit != nil
        textView.onFileDrop = onFileDrop
        textView.onFileDropTargeted = onFileDropTargeted
        context.coordinator.display(buffer)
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
        static let endTolerance: CGFloat = 40

        var onEdit: ((String) -> Void)?
        private weak var buffer: TextBuffer?
        private var displayedRevision = -1
        private var displayedContentID = -1
        private var hasMark = false
        private weak var textView: NSTextView?
        private var isHighlightScheduled = false
        private var handledFocusRequest = 0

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
            onEdit?(textView.string)
            if let buffer {
                displayedRevision = buffer.revision
                displayedContentID = buffer.contentID
            }
            scheduleHighlight()
        }

        func display(_ buffer: TextBuffer) {
            guard let textView, buffer !== self.buffer || buffer.revision != displayedRevision else { return }
            if buffer === self.buffer, buffer.revision == displayedRevision + 1, let edit = buffer.lastEdit {
                replaceTail(of: textView, with: edit)
            } else {
                let isSameContent = buffer === self.buffer && buffer.contentID == displayedContentID
                let origin = textView.visibleRect.origin
                textView.string = buffer.text
                if isSameContent {
                    textView.scroll(origin)
                } else {
                    textView.scrollToBeginningOfDocument(nil)
                }
            }
            self.buffer = buffer
            displayedRevision = buffer.revision
            displayedContentID = buffer.contentID
        }

        private func replaceTail(of textView: NSTextView, with edit: TextBuffer.TailEdit) {
            guard let storage = textView.textStorage else { return }
            let isAtEnd = textView.visibleRect.maxY >= textView.bounds.maxY - Self.endTolerance
            let tail = NSRange(location: storage.length - edit.removedLength, length: edit.removedLength)
            storage.replaceCharacters(in: tail, with: NSAttributedString(
                string: edit.text,
                attributes: textView.typingAttributes
            ))
            if isAtEnd { textView.scrollToEndOfDocument(nil) }
        }

        func mark(_ range: NSRange?, focusRequest: Int) {
            guard let textView, let layoutManager = textView.layoutManager else { return }
            guard range != nil || hasMark else { return }
            let length = textView.textStorage?.length ?? 0
            layoutManager.removeTemporaryAttribute(
                .backgroundColor,
                forCharacterRange: NSRange(location: 0, length: length)
            )
            hasMark = false
            guard let range, NSMaxRange(range) <= length else { return }
            hasMark = true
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
            guard let content = textView.textStorage?.mutableString else { return }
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
