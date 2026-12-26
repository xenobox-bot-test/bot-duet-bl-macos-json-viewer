import Foundation

public struct JSONPredicate: Hashable, Sendable {
    public let source: String
    let expression: FilterExpression

    public init(_ source: String) throws {
        self.source = source
        var parser = JSONPathParser(source)
        expression = try parser.parsePredicate()
    }

    public func matches(_ value: JSONValue) -> Bool {
        PathEvaluator(root: value).evaluate(expression, at: value)
    }
}

public struct LogFilter: Hashable, Sendable {
    public enum Condition: Hashable, Sendable {
        case path(JSONPathQuery)
        case predicate(JSONPredicate)

        public init?(_ source: String) throws {
            let trimmed = source.trimmingCharacters(in: .whitespaces)
            guard let first = trimmed.first else { return nil }
            if "@!(".contains(first) {
                self = .predicate(try JSONPredicate(trimmed))
            } else {
                self = .path(try JSONPathQuery(trimmed))
            }
        }

        public func matches(_ value: JSONValue) -> Bool {
            switch self {
            case .path(let query):
                return query.hasMatch(in: value)
            case .predicate(let predicate):
                return predicate.matches(value)
            }
        }
    }

    public var levels: Set<LogLevel>
    public var keyword: String
    public var condition: Condition?
    public var timeRange: LogTimeRange?
    public var pattern: LogPattern?

    public init(
        levels: Set<LogLevel> = [],
        keyword: String = "",
        condition: Condition? = nil,
        timeRange: LogTimeRange? = nil,
        pattern: LogPattern? = nil
    ) {
        self.levels = levels
        self.keyword = keyword
        self.condition = condition
        self.timeRange = timeRange
        self.pattern = pattern
    }

    public var isEmpty: Bool {
        levels.isEmpty && keyword.isEmpty && condition == nil && timeRange == nil && pattern == nil
    }

    public func matches(_ entry: LogEntry) -> Bool {
        (pattern == nil || pattern == LogPattern(of: entry)) && matches(entry, keyword: KeywordMatcher(keyword, allowsExpression: true))
    }

    public func apply(to entries: [LogEntry]) -> [LogEntry] {
        guard !isEmpty else { return entries }
        let matcher = KeywordMatcher(keyword, allowsExpression: true)
        guard let pattern else { return entries.filter { matches($0, keyword: matcher) } }
        var isInPattern = false
        return entries.filter { entry in
            if !entry.isContinuation { isInPattern = entry.level == pattern.level && LogPattern(of: entry) == pattern }
            return isInPattern && matches(entry, keyword: matcher)
        }
    }

    private func matches(_ entry: LogEntry, keyword matcher: KeywordMatcher) -> Bool {
        if !levels.isEmpty {
            guard let level = entry.level, levels.contains(level) else { return false }
        }
        if let timeRange {
            guard let time = entry.time, timeRange.contains(time) else { return false }
        }
        if !keyword.isEmpty, !matcher.matches(entry.record.rawText), !matcher.matches(entry.message) {
            return false
        }
        if let condition {
            guard let value = entry.record.value, condition.matches(value) else { return false }
        }
        return true
    }
}
