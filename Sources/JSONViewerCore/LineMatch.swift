import Foundation

public struct LineMatch: Hashable, Sendable {
    public let line: Int
    public let range: Range<Int>
    public let excerpt: [TextSegment]
}

extension KeywordMatcher {
    private static let lengthBeforeMatch = 40
    private static let lengthAfterMatch = 160

    public func lineMatches(in text: String, limit: Int) -> [LineMatch] {
        guard !query.isEmpty else { return [] }
        var text = text
        return text.withUTF8 { bytes in
            guard let base = bytes.baseAddress else { return [] }
            var matches: [LineMatch] = []
            var line = 1
            var start = 0
            while start < bytes.count, matches.count < limit, !Task.isCancelled {
                let end = memchr(base + start, Int32(Byte.lineFeed), bytes.count - start)
                    .map { UnsafeRawPointer($0) - UnsafeRawPointer(base) } ?? bytes.count
                let source = UnsafeBufferPointer(rebasing: bytes[start..<end])
                if mayMatch(source) {
                    append(String(decoding: source, as: UTF8.self), line: line, offset: start, limit: limit, to: &matches)
                }
                line += 1
                start = end + 1
            }
            return matches
        }
    }

    private func append(_ source: String, line: Int, offset: Int, limit: Int, to matches: inout [LineMatch]) {
        var start = source.startIndex
        while matches.count < limit, !Task.isCancelled, let match = firstMatch(in: source, from: start) {
            let lowerBound = offset + source.utf8.distance(from: source.startIndex, to: match.lowerBound)
            matches.append(LineMatch(
                line: line,
                range: lowerBound..<(lowerBound + source[match].utf8.count),
                excerpt: KeywordMatcher.excerpt(of: source, around: match)
            ))
            guard let next = source.index(
                match.upperBound,
                offsetBy: KeywordMatcher.lengthAfterMatch,
                limitedBy: source.endIndex
            ) else { return }
            start = next
        }
    }

    private static func excerpt(of source: String, around match: Range<String.Index>) -> [TextSegment] {
        let start = source.index(match.lowerBound, offsetBy: -lengthBeforeMatch, limitedBy: source.startIndex)
        let before = start.map { "…\(source[$0..<match.lowerBound])" }
            ?? String(source[..<match.lowerBound].drop(while: \.isWhitespace))
        let end = source.index(match.upperBound, offsetBy: lengthAfterMatch, limitedBy: source.endIndex)
        let after = end.map { "\(source[match.upperBound..<$0])…" } ?? String(source[match.upperBound...])
        return [
            TextSegment(text: before, isMatch: false),
            TextSegment(text: String(source[match].prefix(lengthAfterMatch)), isMatch: true),
            TextSegment(text: after, isMatch: false)
        ].filter { !$0.text.isEmpty }
    }
}

extension TextSearch {
    public static func utf16Range(ofUTF8 range: Range<Int>, in text: String) -> Range<Int>? {
        guard range.upperBound <= text.utf8.count else { return nil }
        let start = text.utf8.index(text.startIndex, offsetBy: range.lowerBound)
        let end = text.utf8.index(start, offsetBy: range.count)
        let lowerBound = text.utf16.distance(from: text.startIndex, to: start)
        return lowerBound..<(lowerBound + text.utf16.distance(from: start, to: end))
    }
}
