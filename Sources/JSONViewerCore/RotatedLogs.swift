import Foundation

public enum RotatedLogs {
    public static func names(rotatedWith name: String, in names: [String]) -> [String] {
        let family = RotatedLogName(name).family
        var found: [RotatedLogName: String] = [RotatedLogName(name): name]
        let stem = family.prefix { $0 != "." }
        for other in names where other != name && other.hasPrefix(stem) {
            let parts = RotatedLogName(other)
            guard parts.family == family else { continue }
            if let known = found[parts], known == name || CompressedFormat.contentName(for: known) == known { continue }
            found[parts] = other
        }
        return found.sorted { $0.key.isOlder(than: $1.key) }.map(\.value)
    }

    public static func joined(_ sources: [[LogEntry]]) -> (order: [Int], entries: [LogEntry]) {
        let order = order(of: sources)
        var entries: [LogEntry] = []
        entries.reserveCapacity(sources.reduce(0) { $0 + $1.count })
        for (position, source) in order.enumerated() {
            for entry in sources[source] {
                entries.append(entry.placed(atLine: entries.count + 1, source: position))
            }
        }
        return (order, entries)
    }

    private static func order(of sources: [[LogEntry]]) -> [Int] {
        let times = sources.map { entries in entries.lazy.compactMap(\.time).first { $0.detail == .full } }
        guard let reference = times.lazy.compactMap({ $0 }).first else { return Array(sources.indices) }
        let distances = times.map { $0?.distance(from: reference) }
        guard zip(distances, sources).allSatisfy({ $0 != nil || $1.isEmpty }) else { return Array(sources.indices) }
        let filled = sources.indices.filter { distances[$0] != nil }
        let sorted = filled.sorted { (distances[$0] ?? 0, $0) < (distances[$1] ?? 0, $1) }
        var next = sorted.makeIterator()
        return sources.indices.map { distances[$0] == nil ? $0 : next.next() ?? $0 }
    }
}

struct RotatedLogName: Hashable {
    let family: String
    let date: String
    let number: Int?

    init(_ name: String) {
        let content = CompressedFormat.contentName(for: name)
        if let match = content.wholeMatch(of: RotatedLogName.datedEnd) {
            self.init(family: String(match.1), date: String(match.2), number: match.3.flatMap { Int($0) })
        } else if let match = content.wholeMatch(of: RotatedLogName.datedMiddle) {
            self.init(family: String(match.1) + String(match.4), date: String(match.2), number: match.3.flatMap { Int($0) })
        } else if let match = content.wholeMatch(of: RotatedLogName.numberedEnd) {
            self.init(family: String(match.1), date: "", number: Int(match.2))
        } else if let match = content.wholeMatch(of: RotatedLogName.numberedMiddle) {
            self.init(family: String(match.1) + String(match.3), date: "", number: Int(match.2))
        } else {
            self.init(family: content, date: "", number: nil)
        }
    }

    private init(family: String, date: String, number: Int?) {
        self.family = family
        self.date = date.filter(\.isNumber)
        self.number = number
    }

    func isOlder(than other: RotatedLogName) -> Bool {
        if date != other.date {
            return !date.isEmpty && (other.date.isEmpty || date < other.date)
        }
        guard let number else { return !date.isEmpty && other.number != nil }
        guard let otherNumber = other.number else { return date.isEmpty }
        return date.isEmpty ? number > otherNumber : number < otherNumber
    }

    private static let numberedEnd = #/([^.]+|.+?\.[A-Za-z]+)[._\-]([0-9]{1,3})/#
    private static let numberedMiddle = #/(.*?[^0-9._\-])[._\-]([0-9]{1,3})(\.[A-Za-z]+)/#
    private static let datedEnd = #/(.+?)[._\-]([0-9]{4}-?[0-9]{2}-?[0-9]{2}(?:[T_\-][0-9]{2}(?:[\-:_]?[0-9]{2}){0,2})?)(?:[._\-]([0-9]{1,3}))?/#
    private static let datedMiddle = #/(.+?)[._\-]([0-9]{4}-?[0-9]{2}-?[0-9]{2}(?:[T_\-][0-9]{2}(?:[\-:_]?[0-9]{2}){0,2})?)(?:[._\-]([0-9]{1,3}))?(\.[A-Za-z]+)/#
}

public enum RotatedLogError: LocalizedError, Hashable, Sendable {
    case noneFound

    public var errorDescription: String? {
        switch self {
        case .noneFound:
            return localized("No rotated files such as app.log.1 or app.log.2.gz were found next to this log.")
        }
    }
}
