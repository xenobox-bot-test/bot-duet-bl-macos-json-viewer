import CoreGraphics
import Observation

@MainActor
@Observable
public final class TextBuffer {
    struct TailEdit {
        let keptLength: Int
        let removedLength: Int
        let text: String
    }

    struct Place {
        let contentID: Int
        let origin: CGPoint
        let location: Int
        let lineOffset: CGFloat
    }

    private var content: Uncompared<String>
    public private(set) var revision = 0
    @ObservationIgnored private(set) var contentID = 0
    @ObservationIgnored private(set) var lastEdit: TailEdit?
    @ObservationIgnored var place: Place?
    @ObservationIgnored var requestedRange: Range<Int>?
    private(set) var rangeRequest = 0

    public init(_ text: String = "") {
        content = Uncompared(value: text)
    }

    public var text: String {
        content.value
    }

    func request(_ range: Range<Int>) {
        requestedRange = range
        rangeRequest += 1
    }

    public func replace(with text: String) {
        content = Uncompared(value: text)
        lastEdit = nil
        contentID += 1
        revision += 1
    }

    public func replaceTail(after keptLength: Int, with tail: String) {
        guard keptLength > 0 else { return replace(with: tail) }
        let start = TextBuffer.index(after: keptLength, in: text)
        lastEdit = TailEdit(keptLength: keptLength, removedLength: text[start...].utf16.count, text: tail)
        content.value.replaceSubrange(start..., with: tail)
        revision += 1
    }

    private static func index(after length: Int, in text: String) -> String.Index {
        text.utf8.index(text.startIndex, offsetBy: length, limitedBy: text.endIndex) ?? text.endIndex
    }
}
