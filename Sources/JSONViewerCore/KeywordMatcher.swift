import Foundation

public struct KeywordMatcher: Hashable, Sendable {
    public let query: String
    private let foldedBytes: [UInt8]
    private let isASCII: Bool
    private let expression: NSRegularExpression?
    public let hasInvalidExpression: Bool

    public init(_ query: String, allowsExpression: Bool = false) {
        self.query = query
        let pattern = allowsExpression ? KeywordMatcher.pattern(in: query) : nil
        expression = pattern.flatMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }
        hasInvalidExpression = pattern != nil && expression == nil
        foldedBytes = query.utf8.map(KeywordMatcher.fold)
        isASCII = foldedBytes.allSatisfy { $0 < 0x80 }
    }

    public func matches(_ text: String) -> Bool {
        if let expression { return expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
        guard !foldedBytes.isEmpty else { return true }
        var text = text
        let (isFound, isTextASCII) = text.withUTF8 { (containsFoldedBytes($0), $0.allSatisfy { $0 < 0x80 }) }
        if isFound || isASCII || isTextASCII { return isFound }
        return TextSearch.contains(query, in: text)
    }

    public func segments(of text: String) -> [TextSegment] {
        guard let expression else { return TextSearch.segments(of: text, matching: query) }
        let ranges = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text) }
        return TextSearch.segments(of: text, matches: ranges)
    }

    private static func pattern(in query: String) -> String? {
        guard query.count > 2, query.hasPrefix("/"), query.hasSuffix("/") else { return nil }
        let pattern = String(query.dropFirst().dropLast())
        return pattern.contains { #"\^$|?*+()[]{}"#.contains($0) } ? pattern : nil
    }

    private func containsFoldedBytes(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let length = foldedBytes.count
        guard bytes.count >= length else { return false }
        return foldedBytes.withUnsafeBufferPointer { needle in
            let first = needle[0]
            var start = 0
            let lastStart = bytes.count - length
            while start <= lastStart {
                if KeywordMatcher.fold(bytes[start]) == first {
                    var offset = 1
                    while offset < length, KeywordMatcher.fold(bytes[start + offset]) == needle[offset] {
                        offset += 1
                    }
                    if offset == length { return true }
                }
                start += 1
            }
            return false
        }
    }

    private static func fold(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }
}

extension KeywordMatcher {
    func matchesScalar(in value: JSONValue) -> Bool {
        switch value {
        case .array(let elements):
            return elements.contains { matchesScalar(in: $0) }
        case .object(let members):
            return members.contains { matchesScalar(in: $0.value) }
        case .null:
            return false
        case .bool, .number, .string:
            return value.scalarText.map(matches) == true
        }
    }
}
