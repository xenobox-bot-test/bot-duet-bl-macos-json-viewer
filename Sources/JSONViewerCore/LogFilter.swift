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
    public var hiddenPatterns: Set<LogPattern> {
        didSet { hiddenLevels = LogFilter.levels(of: hiddenPatterns) }
    }
    private var hiddenLevels: Set<LogLevel?>
    public var foldsTraces: Bool
    public var hiddenSources: Set<Int>

    public init(
        levels: Set<LogLevel> = [],
        keyword: String = "",
        condition: Condition? = nil,
        timeRange: LogTimeRange? = nil,
        pattern: LogPattern? = nil,
        hiddenPatterns: Set<LogPattern> = [],
        foldsTraces: Bool = false,
        hiddenSources: Set<Int> = []
    ) {
        self.levels = levels
        self.keyword = keyword
        self.condition = condition
        self.timeRange = timeRange
        self.pattern = pattern
        self.hiddenPatterns = hiddenPatterns
        hiddenLevels = LogFilter.levels(of: hiddenPatterns)
        self.foldsTraces = foldsTraces
        self.hiddenSources = hiddenSources
    }

    public var isEmpty: Bool {
        levels.isEmpty && keyword.isEmpty && condition == nil && timeRange == nil && !limitsPatterns && !foldsTraces
            && hiddenSources.isEmpty
    }

    public func matches(_ entry: LogEntry) -> Bool {
        showsPattern(of: entry) && matches(entry, keyword: KeywordMatcher(keyword))
    }

    public func apply(to entries: [LogEntry], after previous: LogEntry? = nil) -> [LogEntry] {
        guard !isEmpty else { return entries }
        let matcher = KeywordMatcher(keyword)
        guard !foldsTraces else { return folding(entries, keyword: matcher) }
        guard limitsPatterns else { return entries.filter { matches($0, keyword: matcher) } }
        var isShown = previous.map(showsPattern) ?? (pattern == nil)
        return entries.filter { entry in
            if !entry.isContinuation { isShown = showsPattern(of: entry) }
            return isShown && matches(entry, keyword: matcher)
        }
    }

    private func folding(_ entries: [LogEntry], keyword matcher: KeywordMatcher) -> [LogEntry] {
        var shown: [LogEntry] = []
        var waiting: LogEntry?
        for entry in entries {
            if !entry.isContinuation { waiting = showsPattern(of: entry) ? entry : nil }
            guard let first = waiting, matches(entry, keyword: matcher) else { continue }
            shown.append(first)
            waiting = nil
        }
        return shown
    }

    public func matchesFoldedLines(_ entries: [LogEntry], of first: LogEntry) -> Bool {
        guard foldsTraces, showsPattern(of: first) else { return false }
        let matcher = KeywordMatcher(keyword)
        return entries.prefix(while: \.isContinuation).contains { matches($0, keyword: matcher) }
    }

    public static func unfolding(_ shown: [LogEntry], from entries: [LogEntry]) -> [LogEntry] {
        var unfolded: [LogEntry] = []
        var row = 0
        for entry in shown {
            while row < entries.count, entries[row].id < entry.id { row += 1 }
            unfolded.append(entry)
            row += 1
            while row < entries.count, entries[row].isContinuation {
                unfolded.append(entries[row])
                row += 1
            }
        }
        return unfolded
    }

    public func addingNearbyLines(to matches: [LogEntry], count: Int, from entries: [LogEntry]) -> [LogEntry] {
        let lines = LogFilter.addingLines(around: matches, count: count, from: entries)
        guard count > 0, foldsTraces || !hiddenSources.isEmpty else { return lines }
        return lines.filter { !(foldsTraces && $0.isContinuation) && !hiddenSources.contains($0.source) }
    }

    public static func addingLines(
        around matches: [LogEntry],
        count: Int,
        from entries: [LogEntry]
    ) -> [LogEntry] {
        guard count > 0 else { return matches }
        var shown: [LogEntry] = []
        var row = 0
        var end = 0
        for match in matches {
            while row < entries.count, entries[row].id < match.id { row += 1 }
            let start = max(end, row - count)
            end = max(end, min(row + count + 1, entries.count))
            shown += entries[min(start, end)..<end]
        }
        return shown
    }

    private static func levels(of patterns: Set<LogPattern>) -> Set<LogLevel?> {
        Set(patterns.map(\.level))
    }

    private var limitsPatterns: Bool {
        pattern != nil || !hiddenPatterns.isEmpty
    }

    private func showsPattern(of entry: LogEntry) -> Bool {
        if let pattern, pattern.level != entry.level { return false }
        guard pattern != nil || hiddenLevels.contains(entry.level) else { return true }
        let own = LogPattern(of: entry)
        return (pattern == nil || pattern == own) && !hiddenPatterns.contains(own)
    }

    private func matches(_ entry: LogEntry, keyword matcher: KeywordMatcher) -> Bool {
        guard !hiddenSources.contains(entry.source) else { return false }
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
