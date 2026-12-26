import Foundation

public enum LogMergeError: LocalizedError, Hashable, Sendable {
    case notALog
    case noTimes
    case differentTimes

    public var errorDescription: String? {
        switch self {
        case .notALog:
            return localized("Only log files can be merged.")
        case .noTimes:
            return localized("Both logs need times to be put in order.")
        case .differentTimes:
            return localized("One log writes dates and the other does not, so their lines cannot be put in order.")
        }
    }
}

public struct LogMerge: Sendable {
    public let entries: [LogEntry]

    public init(_ first: [LogEntry], with second: [LogEntry], source: Int) throws {
        guard let reference = LogMerge.firstTime(in: first), let other = LogMerge.firstTime(in: second) else {
            throw LogMergeError.noTimes
        }
        guard reference.detail == other.detail else { throw LogMergeError.differentTimes }
        let firstPositions = LogMerge.positions(of: first, from: reference)
        let secondPositions = LogMerge.positions(of: second, from: reference)
        var merged: [LogEntry] = []
        merged.reserveCapacity(first.count + second.count)
        var firstIndex = 0
        var secondIndex = 0
        var tookSecond = false
        while firstIndex < first.count || secondIndex < second.count {
            if firstIndex == first.count {
                tookSecond = true
            } else if secondIndex == second.count {
                tookSecond = false
            } else if (tookSecond ? second[secondIndex] : first[firstIndex]).timestamp != nil || merged.isEmpty {
                tookSecond = secondPositions[secondIndex] < firstPositions[firstIndex]
            }
            let line = merged.count + 1
            if tookSecond {
                merged.append(second[secondIndex].placed(atLine: line, source: source))
                secondIndex += 1
            } else {
                merged.append(first[firstIndex].placed(atLine: line, source: first[firstIndex].source))
                firstIndex += 1
            }
        }
        entries = merged
    }

    private static func firstTime(in entries: [LogEntry]) -> LogTime? {
        entries.lazy.compactMap(\.time).first
    }

    private static func positions(of entries: [LogEntry], from reference: LogTime) -> [Int64] {
        var position = Int64.min
        var days: Int64 = 0
        return entries.map { entry in
            guard let time = entry.time, time.detail == reference.detail else { return position }
            var next = time.distance(from: reference) + days
            if reference.detail == .clock, position != .min, next < position - LogTime.day / 2 {
                days += LogTime.day
                next += LogTime.day
            }
            position = next
            return next
        }
    }
}
