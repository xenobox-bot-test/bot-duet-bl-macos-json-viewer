import AppKit
import JSONViewerCore
import SwiftUI

struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool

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
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.isEditable = isEditable
        if textView.string != text {
            textView.string = text
            textView.scrollToBeginningOfDocument(nil)
        }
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
        let textView = NSTextView(frame: .zero, textContainer: container)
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
