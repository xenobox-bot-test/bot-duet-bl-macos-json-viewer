import AppKit
import JSONViewerCore

final class LineTracker: NSObject, NSTextStorageDelegate {
    private(set) var index = LineIndex()

    func follow(_ storage: NSTextStorage) {
        index = LineIndex()
        index.replace(0..<0, withLength: storage.length, in: storage.mutableString)
        storage.delegate = self
    }

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        let start = editedRange.location
        index.replace(
            start..<(start + editedRange.length - delta),
            withLength: editedRange.length,
            in: textStorage.mutableString
        )
    }
}

final class NumberedTextView: NSView {
    let scrollView: NSScrollView
    let lineNumbers: LineNumberView

    init(scrollView: NSScrollView, textView: NSTextView, tracker: LineTracker) {
        self.scrollView = scrollView
        lineNumbers = LineNumberView(textView: textView, tracker: tracker)
        super.init(frame: .zero)
        addSubview(scrollView)
        addSubview(lineNumbers)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        let (numbers, text) = bounds.divided(atDistance: min(lineNumbers.thickness, bounds.width), from: .minXEdge)
        lineNumbers.frame = numbers
        scrollView.frame = text
    }
}

final class LineNumberView: NSView {
    struct Label: Equatable {
        let line: Int
        let top: CGFloat
        let height: CGFloat
    }

    private static let padding: CGFloat = 6
    private static let minimumDigits = 3
    private static let fontSize: CGFloat = 10

    private(set) var thickness: CGFloat = 0
    private let tracker: LineTracker
    private weak var textView: NSTextView?
    private var font = NSFont.monospacedDigitSystemFont(ofSize: LineNumberView.fontSize, weight: .regular)

    var textScale: CGFloat = 1 {
        didSet {
            font = .monospacedDigitSystemFont(ofSize: Self.fontSize * textScale, weight: .regular)
            refresh()
        }
    }

    init(textView: NSTextView, tracker: LineTracker) {
        self.tracker = tracker
        self.textView = textView
        super.init(frame: .zero)
        clipsToBounds = true
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool {
        true
    }

    func refresh() {
        let digits = max(String(tracker.index.lineCount).count, Self.minimumDigits)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        let newThickness = (CGFloat(digits) * digitWidth + Self.padding * 2).rounded(.up)
        if newThickness != thickness {
            thickness = newThickness
            superview?.needsLayout = true
        }
        needsDisplay = true
    }

    func visibleLabels() -> [Label] {
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer,
              let content = textView.textStorage?.mutableString else { return [] }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        var labels: [Label] = []
        func add(_ line: Int, _ rect: NSRect) {
            let area = convert(NSRect(x: 0, y: rect.minY + origin.y, width: 1, height: rect.height), from: textView)
            labels.append(Label(line: line, top: area.minY, height: area.height))
        }
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        var line = 0
        if glyphs.length > 0 {
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, lineGlyphs, _ in
                let start = layoutManager.characterIndexForGlyph(at: lineGlyphs.location)
                let isLineStart = start == 0 || content.character(at: start - 1) == 10
                if line == 0 {
                    line = self.tracker.index.line(at: start, in: content)
                } else if isLineStart {
                    line += 1
                }
                if isLineStart { add(line, rect) }
            }
        }
        let extra = layoutManager.extraLineFragmentRect
        if extra.height > 0, extra.intersects(visible) || content.length == 0 {
            add(tracker.index.lineCount, extra)
        }
        return labels
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        for label in visibleLabels() {
            let text = String(label.line) as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(
                at: NSPoint(
                    x: bounds.maxX - Self.padding - size.width,
                    y: label.top + (label.height - size.height) / 2
                ),
                withAttributes: attributes
            )
        }
    }
}
