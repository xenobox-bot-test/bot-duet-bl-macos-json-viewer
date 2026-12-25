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

private struct DetachedText: @unchecked Sendable {
    let storage: NSTextStorage

    func releaseInBackground() {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(1))
            withExtendedLifetime(self) {}
        }
    }
}

struct CodeTextView: NSViewRepresentable {
    let buffer: TextBuffer
    let revision: Int
    var onEdit: ((String) -> Void)?
    var errorRange: Range<Int>?
    var errorFocusRequest = 0
    var findRequest = FindRequest()
    var onFileDrop: (URL) -> Void = { _ in }
    var onFileDropTargeted: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(findRequest: findRequest)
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
        textView.onFileDrop = onFileDrop
        textView.onFileDropTargeted = onFileDropTargeted
        context.coordinator.display(buffer)
        context.coordinator.mark(errorRange.map { NSRange($0) }, focusRequest: errorFocusRequest)
        context.coordinator.scheduleHighlight()
        context.coordinator.find(findRequest)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.keepPlace()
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
        static let chunkLength = 262_144
        static let longestTextWithPlace = 8 * 1_048_576

        var onEdit: ((String) -> Void)?
        private weak var buffer: TextBuffer?
        private var displayedRevision = -1
        private var displayedContentID = -1
        private var shownLength: Int?
        private var originToRestore: NSPoint?
        private var requestedMark: (range: NSRange?, focusRequest: Int) = (nil, 0)
        private var hasMark = false
        private weak var textView: NSTextView?
        private var isHighlightScheduled = false
        private var handledFocusRequest = 0
        private var handledFindRequest: FindRequest

        init(findRequest: FindRequest = FindRequest()) {
            handledFindRequest = findRequest
        }

        func attach(to scrollView: NSScrollView, textView: NSTextView) {
            self.textView = textView
            scrollView.contentView.postsBoundsChangedNotifications = true
            scrollView.contentView.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(visibleAreaDidChange),
                    name: name,
                    object: scrollView.contentView
                )
            }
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
            defer { updateEditability() }
            guard let textView, buffer !== self.buffer || buffer.revision != displayedRevision else { return }
            if buffer === self.buffer, buffer.revision == displayedRevision + 1, let edit = buffer.lastEdit,
               shownLength.map({ $0 <= edit.keptLength }) ?? true {
                if shownLength == nil { replaceTail(of: textView, with: edit) }
            } else {
                let isSameContent = buffer === self.buffer && buffer.contentID == displayedContentID
                if self.buffer == nil {
                    originToRestore = keptOrigin(of: buffer)
                } else {
                    originToRestore = isSameContent ? originToRestore ?? textView.visibleRect.origin : nil
                }
                showBeginning(of: buffer.text, in: textView)
            }
            self.buffer = buffer
            displayedRevision = buffer.revision
            displayedContentID = buffer.contentID
        }

        private func showBeginning(of text: String, in textView: NSTextView) {
            let wasLoading = shownLength != nil
            let beginning = chunk(of: text, from: 0)
            if textView.enclosingScrollView?.isFindBarVisible == true {
                performFinderAction(.hideFindInterface, in: textView)
            }
            detachLongText(from: textView)
            textView.string = beginning
            let isComplete = beginning.utf8.count == text.utf8.count
            shownLength = isComplete ? nil : beginning.utf8.count
            if originToRestore == nil { textView.scroll(.zero) }
            if isComplete, buffer == nil {
                RunLoop.main.perform(inModes: [.common]) { [weak self, weak textView] in
                    MainActor.assumeIsolated {
                        guard let self, let textView else { return }
                        self.restoreOrigin(in: textView)
                    }
                }
            } else if isComplete {
                restoreOrigin(in: textView)
            } else if !wasLoading {
                scheduleNextChunk()
            }
        }

        private func detachLongText(from textView: NSTextView) {
            guard let layoutManager = textView.layoutManager, let storage = layoutManager.textStorage,
                  storage.length > Self.chunkLength else { return }
            layoutManager.replaceTextStorage(NSTextStorage())
            DetachedText(storage: storage).releaseInBackground()
        }

        private func scheduleNextChunk() {
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.showNextChunk() }
            }
        }

        private func showNextChunk() {
            guard let shownLength, let text = buffer?.text, let textView, let storage = textView.textStorage else {
                return
            }
            let next = chunk(of: text, from: shownLength)
            storage.append(NSAttributedString(string: next, attributes: textView.typingAttributes))
            guard shownLength + next.utf8.count >= text.utf8.count else {
                self.shownLength = shownLength + next.utf8.count
                scheduleNextChunk()
                return
            }
            self.shownLength = nil
            restoreOrigin(in: textView)
            updateEditability()
            mark(requestedMark.range, focusRequest: requestedMark.focusRequest)
            scheduleHighlight()
        }

        private func chunk(of text: String, from offset: Int) -> String {
            let start = text.utf8.index(text.startIndex, offsetBy: offset)
            let end = text.utf8.index(start, offsetBy: Self.chunkLength, limitedBy: text.endIndex) ?? text.endIndex
            return String(text[start..<end])
        }

        func keepPlace() {
            guard shownLength == nil, let buffer, buffer.revision == displayedRevision, let textView else { return }
            buffer.place = TextBuffer.Place(contentID: buffer.contentID, origin: textView.visibleRect.origin)
        }

        private func keptOrigin(of buffer: TextBuffer) -> NSPoint? {
            guard let place = buffer.place, place.contentID == buffer.contentID, place.origin != .zero,
                  buffer.text.utf8.count <= Self.longestTextWithPlace else { return nil }
            return place.origin
        }

        private func restoreOrigin(in textView: NSTextView) {
            guard let originToRestore else { return }
            if let layoutManager = textView.layoutManager, let container = textView.textContainer,
               (textView.textStorage?.length ?? 0) <= Self.longestTextWithPlace {
                let end = originToRestore.y + textView.visibleRect.height
                layoutManager.ensureLayout(
                    forBoundingRect: NSRect(x: 0, y: 0, width: textView.visibleRect.width, height: end),
                    in: container
                )
            }
            textView.scroll(originToRestore)
            self.originToRestore = nil
        }

        private func updateEditability() {
            textView?.isEditable = onEdit != nil && shownLength == nil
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
            requestedMark = (range, focusRequest)
            guard shownLength == nil, let textView, let layoutManager = textView.layoutManager else { return }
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

        func find(_ request: FindRequest) {
            guard request != handledFindRequest else { return }
            handledFindRequest = request
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let textView = self.textView else { return }
                    if request.action == .showFindInterface { textView.window?.makeFirstResponder(textView) }
                    self.performFinderAction(request.action, in: textView)
                }
            }
        }

        private func performFinderAction(_ action: NSTextFinder.Action, in textView: NSTextView) {
            let sender = NSMenuItem()
            sender.tag = action.rawValue
            textView.performTextFinderAction(sender)
        }

        @objc private func visibleAreaDidChange() {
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
