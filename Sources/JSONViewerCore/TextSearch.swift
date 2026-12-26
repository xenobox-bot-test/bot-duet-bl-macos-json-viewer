import Foundation

public struct TextSegment: Hashable, Sendable {
    public let text: String
    public let isMatch: Bool

    public init(text: String, isMatch: Bool) {
        self.text = text
        self.isMatch = isMatch
    }
}

public enum TextSearch {
    public static func contains(_ query: String, in text: String) -> Bool {
        text.range(of: query, options: .caseInsensitive) != nil
    }

    public static func segments(of text: String, matching query: String) -> [TextSegment] {
        guard !query.isEmpty else { return [TextSegment(text: text, isMatch: false)] }
        var matches: [Range<String.Index>] = []
        var start = text.startIndex
        while start < text.endIndex,
              let match = text.range(of: query, options: .caseInsensitive, range: start..<text.endIndex),
              !match.isEmpty {
            matches.append(match)
            start = match.upperBound
        }
        return segments(of: text, matches: matches)
    }

    static func segments(of text: String, matches: [Range<String.Index>]) -> [TextSegment] {
        var segments: [TextSegment] = []
        var start = text.startIndex
        for match in matches where !match.isEmpty {
            if match.lowerBound > start {
                segments.append(TextSegment(text: String(text[start..<match.lowerBound]), isMatch: false))
            }
            segments.append(TextSegment(text: String(text[match]), isMatch: true))
            start = match.upperBound
        }
        if start < text.endIndex || segments.isEmpty {
            segments.append(TextSegment(text: String(text[start...]), isMatch: false))
        }
        return segments
    }
}

public struct TreeSearch: Sendable {
    public static let defaultLimit = 10_000

    public let query: String
    public let limit: Int
    private let matcher: KeywordMatcher

    public init(query: String, limit: Int = TreeSearch.defaultLimit) {
        self.query = query
        self.limit = limit
        matcher = KeywordMatcher(query)
    }

    public func paths(in root: JSONValue) -> [TreePath] {
        guard !query.isEmpty else { return [] }
        var results: [TreePath] = []
        var path: TreePath = []
        collect(root, key: nil, path: &path, into: &results)
        return results
    }

    private func collect(_ value: JSONValue, key: String?, path: inout TreePath, into results: inout [TreePath]) {
        guard results.count < limit else { return }
        if key.map(matcher.matches) == true || value.scalarText.map(matcher.matches) == true {
            results.append(path)
        }
        switch value {
        case .array(let elements):
            for (position, element) in elements.enumerated() {
                path.append(position)
                collect(element, key: nil, path: &path, into: &results)
                path.removeLast()
            }
        case .object(let members):
            for (position, member) in members.enumerated() {
                path.append(position)
                collect(member.value, key: member.key, path: &path, into: &results)
                path.removeLast()
            }
        case .null, .bool, .number, .string:
            return
        }
    }
}

extension JSONValue {
    public var scalarText: String? {
        switch self {
        case .null:
            return "null"
        case .bool(let flag):
            return flag ? "true" : "false"
        case .number(let number):
            return number.literal
        case .string(let text):
            return text
        case .array, .object:
            return nil
        }
    }
}
