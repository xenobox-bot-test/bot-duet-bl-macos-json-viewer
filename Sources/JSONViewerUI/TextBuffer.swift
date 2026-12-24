import Observation

@MainActor
@Observable
public final class TextBuffer {
    struct TailEdit {
        let keptLength: Int
        let removedLength: Int
        let text: String
    }

    public private(set) var text: String
    public private(set) var revision = 0
    @ObservationIgnored private(set) var contentID = 0
    @ObservationIgnored private(set) var lastEdit: TailEdit?

    public init(_ text: String = "") {
        self.text = text
    }

    public func replace(with text: String) {
        self.text = text
        lastEdit = nil
        contentID += 1
        revision += 1
    }

    public func replaceTail(after keptLength: Int, with tail: String) {
        guard keptLength > 0 else { return replace(with: tail) }
        let start = TextBuffer.index(after: keptLength, in: text)
        lastEdit = TailEdit(keptLength: keptLength, removedLength: text[start...].utf16.count, text: tail)
        text.replaceSubrange(start..., with: tail)
        revision += 1
    }

    private static func index(after length: Int, in text: String) -> String.Index {
        text.utf8.index(text.startIndex, offsetBy: length, limitedBy: text.endIndex) ?? text.endIndex
    }
}
