import Foundation

public struct LogSummary: Equatable, Sendable {
    public struct Kind: Equatable, Sendable {
        public let count: Int
        public let firstLine: LogEntry.ID
        public let example: String
    }

    private static let mostKinds = 5
    private static let longestExample = 160

    public let name: String
    public let lineCount: Int
    public let start: String?
    public let end: String?
    public let levelCounts: [LogLevel: Int]
    public let shownLevel: LogLevel?
    public let kinds: [Kind]
    public let kindCount: Int

    public init(of entries: [LogEntry], named name: String) {
        self.name = name
        lineCount = entries.count
        start = entries.first { $0.timestamp != nil }?.timestamp
        end = entries.last { $0.timestamp != nil }?.timestamp
        let lines = entries.filter { !$0.isContinuation }
        var counts: [LogLevel: Int] = [:]
        for line in lines {
            if let level = line.level { counts[level, default: 0] += 1 }
        }
        levelCounts = counts
        let level = LogLevel.allCases.last { counts[$0] != nil && LogSummary.isProblem($0) }
        shownLevel = level
        let shown = level.map { level in lines.filter { $0.level == level } } ?? lines
        let groups = LogGrouping(entries: shown).ranked
        kindCount = groups.count
        let ranked = groups.prefix(LogSummary.mostKinds)
        let examples = Set(ranked.map { $0.lines[0] })
        let messages = Dictionary(shown.lazy.filter { examples.contains($0.id) }.map { ($0.id, $0.message) }) { first, _ in first }
        kinds = ranked.map { group in
            Kind(count: group.lines.count, firstLine: group.lines[0], example: LogSummary.short(messages[group.lines[0]] ?? group.pattern.text))
        }
    }

    public var markdown: String {
        var lines = ["**\(name)**", ""]
        lines.append("- " + (lineCount == 1 ? localized("1 line") : localized("\(lineCount) lines")))
        if let start, let end { lines.append("- " + localized("\(start) to \(end)")) }
        let counts = LogLevel.allCases.reversed().compactMap { level in
            levelCounts[level].map { "\(level.rawValue.uppercased()) \($0)" }
        }
        if !counts.isEmpty { lines.append("- " + counts.joined(separator: ", ")) }
        guard !kinds.isEmpty else { return lines.joined(separator: "\n") + "\n" }
        let subject = shownLevel?.rawValue.uppercased()
        lines += ["", subject.map { localized("Most frequent \($0) lines:") } ?? localized("Most frequent lines:"), ""]
        lines += kinds.map { "- \($0.count)× `\($0.example)` (\(localized("line \($0.firstLine)")))" }
        if kindCount > kinds.count { lines.append("- " + localized("and \(kindCount - kinds.count) other kinds")) }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func isProblem(_ level: LogLevel) -> Bool {
        switch level {
        case .warning, .error, .fatal:
            return true
        case .trace, .debug, .info:
            return false
        }
    }

    private static func short(_ message: String) -> String {
        let line = message.prefix(while: { !$0.isNewline }).replacing("`", with: "'")
        return line.count > longestExample ? "\(line.prefix(longestExample))…" : String(line)
    }
}
