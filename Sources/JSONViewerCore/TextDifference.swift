public struct TextDifference: Hashable, Sendable {
    public struct Side: Hashable, Sendable {
        public let text: String
        public let changed: Range<Int>

        init(lead: String, change: Substring, tail: String, starts: Bool, ends: Bool) {
            let isLong = change.count > TextDifference.longestPart
            let shown = TextDifference.escaped(change.prefix(TextDifference.longestPart))
            let start = (starts ? "\"" : "…") + lead
            text = start + shown + (isLong ? "…" : tail + (ends ? "\"" : "…"))
            changed = start.utf16.count..<start.utf16.count + shown.utf16.count
        }
    }

    private static let longestText = 50_000
    private static let longestPart = 200
    private static let longestLead = 40
    private static let shownLead = 16
    private static let leastInCommon = 3

    public let before: Side
    public let after: Side

    public init?(_ before: String, _ after: String) {
        guard before != after, max(before.utf8.count, after.utf8.count) <= TextDifference.longestText else { return nil }
        let leadCount = zip(before, after).prefix { $0 == $1 }.count
        let (beforeRest, afterRest) = (before.dropFirst(leadCount), after.dropFirst(leadCount))
        let tailCount = zip(beforeRest.reversed(), afterRest.reversed()).prefix { $0 == $1 }.count
        guard leadCount + tailCount >= TextDifference.leastInCommon else { return nil }
        let isWhole = leadCount <= TextDifference.longestLead
        let shownLead = before.prefix(leadCount).suffix(isWhole ? leadCount : TextDifference.shownLead)
        let lead = TextDifference.escaped(shownLead)
        let tail = TextDifference.escaped(before.suffix(tailCount).prefix(TextDifference.longestPart))
        let ends = tailCount <= TextDifference.longestPart
        self.before = Side(lead: lead, change: beforeRest.dropLast(tailCount), tail: tail, starts: isWhole, ends: ends)
        self.after = Side(lead: lead, change: afterRest.dropLast(tailCount), tail: tail, starts: isWhole, ends: ends)
    }

    private static func escaped(_ text: Substring) -> String {
        String(JSONFormatter(style: .compact).string(from: .string(String(text))).dropFirst().dropLast())
    }
}

extension JSONChange {
    public var textDifference: TextDifference? {
        guard case .string(let before)? = left, case .string(let after)? = right else { return nil }
        return TextDifference(before, after)
    }
}
