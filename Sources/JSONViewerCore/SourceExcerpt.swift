public struct SourceExcerpt: Hashable, Sendable {
    public let line: Int
    public let leading: String
    public let marked: String
    public let trailing: String

    public init(error: JSONParseError, in text: String, radius: Int = 40) {
        let utf8 = text.utf8
        let target = utf8.index(utf8.startIndex, offsetBy: error.offset, limitedBy: utf8.endIndex) ?? utf8.endIndex
        let position = target.samePosition(in: text) ?? text.endIndex
        let lineStart = text[..<position].lastIndex(where: \.isNewline).map(text.index(after:)) ?? text.startIndex
        let lineEnd = text[position...].firstIndex(where: \.isNewline) ?? text.endIndex
        let start = text.index(position, offsetBy: -radius, limitedBy: lineStart) ?? lineStart
        let markEnd = position < lineEnd ? text.index(after: position) : position
        let end = text.index(markEnd, offsetBy: radius, limitedBy: lineEnd) ?? lineEnd
        line = error.line
        leading = (start > lineStart ? "…" : "") + text[start..<position]
        marked = String(text[position..<markEnd])
        trailing = text[markEnd..<end] + (end < lineEnd ? "…" : "")
    }
}

extension JSONParseError {
    public func utf16Range(in text: String) -> Range<Int> {
        let utf8 = text.utf8
        let target = utf8.index(utf8.startIndex, offsetBy: offset, limitedBy: utf8.endIndex) ?? utf8.endIndex
        let position = target.samePosition(in: text) ?? text.endIndex
        guard !text.isEmpty else { return 0..<0 }
        let start = position < text.endIndex ? position : text.index(before: text.endIndex)
        let end = text.index(after: start)
        return start.utf16Offset(in: text)..<end.utf16Offset(in: text)
    }
}
