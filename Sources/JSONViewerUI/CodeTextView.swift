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
    static let longestWrappedText = 8 * 1_048_576

    let buffer: TextBuffer
    let revision: Int
    var onEdit: ((String) -> Void)?
    var onSelect: ((Int) -> Void)?
    var errorRange: Range<Int>?
    var errorFocusRequest = 0
    var findRequest = FindRequest()
    var lineRequest = LineRequest()
    var rangeRequest = 0
    var wrapsLines = false
    var hasComments = false
    var onFileDrop: (URL) -> Void = { _ in }
    var onFileDropTargeted: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(findRequest: findRequest, lineRequest: lineRequest)
    }

    func makeNSView(context: Context) -> NumberedTextView {
        let textView = CodeTextView.makeTextView()
        textView.delegate = context.coordinator
        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        return context.coordinator.attach(to: scrollView, textView: textView)
    }

    func updateNSView(_ view: NumberedTextView, context: Context) {
        context.coordinator.onEdit = onEdit
        context.coordinator.onSelect = onSelect
        context.coordinator.hasComments = hasComments
        guard let textView = view.scrollView.documentView as? FileDroppingTextView else { return }
        textView.onFileDrop = onFileDrop
        textView.onFileDropTargeted = onFileDropTargeted
        context.coordinator.resizeText(to: context.environment.textSize)
        context.coordinator.wrapLines(wrapsLines && CodeTextView.canWrapLines(of: buffer.text))
        context.coordinator.display(buffer)
        context.coordinator.mark(errorRange.map { NSRange($0) }, focusRequest: errorFocusRequest)
        context.coordinator.scheduleHighlight()
        context.coordinator.find(findRequest)
        context.coordinator.goTo(lineRequest)
        context.coordinator.showRequestedRange()
    }

    static func canWrapLines(of text: String) -> Bool {
        text.utf8.count <= longestWrappedText
    }

    static func dismantleNSView(_ view: NumberedTextView, coordinator: Coordinator) {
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
        static let longestTextLaidOut = 1_048_576

        var onEdit: ((String) -> Void)?
        var onSelect: ((Int) -> Void)?
        private weak var buffer: TextBuffer?
        private var displayedRevision = -1
        private var displayedContentID = -1
        private var shownLength: Int?
        private var placeToRestore: TextBuffer.Place?
        private var requestedMark: (range: NSRange?, focusRequest: Int) = (nil, 0)
        private var hasMark = false
        var hasComments = false
        private var wrapsLines = false
        private var requestedLine: Int?
        private weak var textView: NSTextView?
        private var isHighlightScheduled = false
        private var handledFocusRequest = 0
        private var handledFindRequest: FindRequest
        private var handledLineRequest: LineRequest
        private let lineTracker = LineTracker()
        private weak var lineNumbers: LineNumberView?

        init(findRequest: FindRequest = FindRequest(), lineRequest: LineRequest = LineRequest()) {
            handledFindRequest = findRequest
            handledLineRequest = lineRequest
        }

        func attach(to scrollView: NSScrollView, textView: NSTextView) -> NumberedTextView {
            self.textView = textView
            if let storage = textView.textStorage { lineTracker.follow(storage) }
            let view = NumberedTextView(scrollView: scrollView, textView: textView, tracker: lineTracker)
            lineNumbers = view.lineNumbers
            scrollView.minMagnification = 0.5
            scrollView.maxMagnification = 4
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
            return view
        }

        func resizeText(to textSize: CGFloat) {
            let magnification = textSize / TextSize.standard
            guard let textView, let scrollView = textView.enclosingScrollView,
                  scrollView.magnification != magnification else { return }
            let origin = textView.visibleRect.origin
            scrollView.magnification = magnification
            textView.scroll(origin)
            lineNumbers?.textScale = magnification
        }

        func wrapLines(_ wraps: Bool) {
            guard wraps != wrapsLines, let textView, let container = textView.textContainer else { return }
            let place = shownLength == nil ? buffer.map { self.place(in: textView, contentID: $0.contentID) } : nil
            wrapsLines = wraps
            textView.enclosingScrollView?.hasHorizontalScroller = !wraps
            textView.isHorizontallyResizable = !wraps
            container.widthTracksTextView = wraps
            if wraps {
                fitWidth()
            } else {
                container.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
                textView.sizeToFit()
            }
            guard let place, place.origin.y > 0 else { return }
            if (textView.textStorage?.length ?? 0) <= Self.longestTextLaidOut {
                textView.scroll(NSPoint(x: 0, y: origin(of: place, in: textView).y))
            } else {
                textView.scrollRangeToVisible(NSRange(location: place.location, length: 0))
            }
        }

        private func fitWidth() {
            guard wrapsLines, let textView, let clipView = textView.enclosingScrollView?.contentView else { return }
            let width = clipView.bounds.width
            guard width > 0, abs(textView.frame.width - width) > 0.5 else { return }
            textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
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

        func textViewDidChangeSelection(_ notification: Notification) {
            guard shownLength == nil, let textView else { return }
            onSelect?(textView.selectedRange().location)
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
                    placeToRestore = keptPlace(of: buffer)
                } else {
                    placeToRestore = isSameContent
                        ? placeToRestore ?? place(in: textView, contentID: buffer.contentID)
                        : nil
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
            if placeToRestore == nil { textView.scroll(.zero) }
            if isComplete, buffer == nil {
                RunLoop.main.perform(inModes: [.common]) { [weak self, weak textView] in
                    MainActor.assumeIsolated {
                        guard let self, let textView else { return }
                        self.restorePlace(in: textView)
                    }
                }
            } else if isComplete {
                restorePlace(in: textView)
            } else if !wasLoading {
                scheduleNextChunk()
            }
        }

        private func detachLongText(from textView: NSTextView) {
            guard let layoutManager = textView.layoutManager, let storage = layoutManager.textStorage,
                  storage.length > Self.chunkLength else { return }
            let emptyStorage = NSTextStorage()
            storage.delegate = nil
            layoutManager.replaceTextStorage(emptyStorage)
            lineTracker.follow(emptyStorage)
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
            restorePlace(in: textView)
            updateEditability()
            mark(requestedMark.range, focusRequest: requestedMark.focusRequest)
            if let requestedLine { select(line: requestedLine, in: textView) }
            showRequestedRange()
            scheduleHighlight()
        }

        private func chunk(of text: String, from offset: Int) -> String {
            let start = text.utf8.index(text.startIndex, offsetBy: offset)
            let end = text.utf8.index(start, offsetBy: Self.chunkLength, limitedBy: text.endIndex) ?? text.endIndex
            return String(text[start..<end])
        }

        func keepPlace() {
            guard shownLength == nil, let buffer, buffer.revision == displayedRevision, let textView else { return }
            buffer.place = place(in: textView, contentID: buffer.contentID)
        }

        private func place(in textView: NSTextView, contentID: Int) -> TextBuffer.Place {
            let origin = textView.visibleRect.origin
            guard let layoutManager = textView.layoutManager, let container = textView.textContainer,
                  (textView.textStorage?.length ?? 0) > 0 else {
                return TextBuffer.Place(contentID: contentID, origin: origin, location: 0, lineOffset: 0)
            }
            let inset = textView.textContainerOrigin
            let glyph = layoutManager.glyphIndex(for: NSPoint(x: 0, y: origin.y - inset.y), in: container)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return TextBuffer.Place(
                contentID: contentID,
                origin: origin,
                location: layoutManager.characterIndexForGlyph(at: glyph),
                lineOffset: origin.y - inset.y - line.minY
            )
        }

        private func keptPlace(of buffer: TextBuffer) -> TextBuffer.Place? {
            guard buffer.requestedRange == nil, let place = buffer.place, place.contentID == buffer.contentID, place.origin != .zero,
                  buffer.text.utf8.count <= Self.longestTextWithPlace else { return nil }
            return place
        }

        private func restorePlace(in textView: NSTextView) {
            guard let placeToRestore else { return }
            textView.scroll(origin(of: placeToRestore, in: textView))
            self.placeToRestore = nil
        }

        private func origin(of place: TextBuffer.Place, in textView: NSTextView) -> NSPoint {
            let length = textView.textStorage?.length ?? 0
            guard place.origin.y > 0, place.location < length, length <= Self.longestTextWithPlace,
                  let layoutManager = textView.layoutManager, let container = textView.textContainer else {
                return place.origin
            }
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: place.location + 1))
            let glyph = layoutManager.glyphIndexForCharacter(at: place.location)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let top = line.minY + textView.textContainerOrigin.y + place.lineOffset
            layoutManager.ensureLayout(
                forBoundingRect: NSRect(
                    x: 0,
                    y: line.minY,
                    width: textView.visibleRect.width,
                    height: textView.visibleRect.height + line.height
                ),
                in: container
            )
            return NSPoint(x: place.origin.x, y: top)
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
            focus(textView)
        }

        private func focus(_ textView: NSTextView) {
            RunLoop.main.perform(inModes: [.common]) { [weak textView] in
                MainActor.assumeIsolated {
                    guard let textView else { return }
                    textView.window?.makeFirstResponder(textView)
                }
            }
        }

        func goTo(_ request: LineRequest) {
            guard request != handledLineRequest else { return }
            handledLineRequest = request
            requestedLine = request.line
            guard shownLength == nil, let textView else { return }
            select(line: request.line, in: textView)
        }

        private func select(line: Int, in textView: NSTextView) {
            requestedLine = nil
            guard let content = textView.textStorage?.mutableString else { return }
            let range = NSRange(lineTracker.index.range(ofLine: line, in: content))
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(NSRange(location: range.location, length: 0))
            focus(textView)
        }

        func showRequestedRange() {
            guard shownLength == nil, buffer?.requestedRange != nil else { return }
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.selectRequestedRange() }
            }
        }

        private func selectRequestedRange() {
            guard shownLength == nil, let buffer, let textView, let requested = buffer.requestedRange else { return }
            buffer.requestedRange = nil
            let range = NSRange(requested)
            guard NSMaxRange(range) <= textView.textStorage?.length ?? 0 else { return }
            textView.setSelectedRange(NSRange(location: range.location, length: 0))
            textView.centerSelectionInVisibleArea(nil)
            textView.setSelectedRange(range)
            focus(textView)
        }

        func find(_ request: FindRequest) {
            guard request != handledFindRequest else { return }
            handledFindRequest = request
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let textView = self.textView else { return }
                    if [.showFindInterface, .showReplaceInterface].contains(request.action) {
                        textView.window?.makeFirstResponder(textView)
                    }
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
            fitWidth()
            lineNumbers?.refresh()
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
            lineNumbers?.refresh()
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let container = textView.textContainer else { return }
            let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
            let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            guard let content = textView.textStorage?.mutableString else { return }
            let lines = content.lineRange(for: visible)
            let range = lines.length <= visible.length + Self.maximumLineExpansion ? lines : visible
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            for token in SyntaxTokenizer.tokens(in: content.substring(with: range), allowsComments: hasComments) {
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
