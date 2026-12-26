import Foundation

public struct JSONColumnSummary: Equatable, Sendable {
    public struct Numbers: Equatable, Sendable {
        public let count: Int
        public let minimum: Double
        public let maximum: Double
        public let sum: Double
        public let median: Double
        public let percentile95: Double

        public var average: Double {
            count == 0 ? 0 : sum / Double(count)
        }

        public var showsPercentile: Bool {
            count >= JSONColumnSummary.leastCountForPercentile
        }

        public var text: String {
            var parts = [localized("min \(Numbers.shown(minimum))"), localized("median \(Numbers.shown(median))")]
            if showsPercentile { parts.append(localized("p95 \(Numbers.shown(percentile95))")) }
            parts += [localized("max \(Numbers.shown(maximum))"), localized("average \(Numbers.shown(average))"), localized("sum \(Numbers.shown(sum))")]
            return parts.joined(separator: ", ")
        }

        static func shown(_ number: Double) -> String {
            number.formatted(.number.precision(.fractionLength(0...3)).locale(JSONColumnSummary.locale))
        }

        init(_ numbers: [Double] = []) {
            let sorted = numbers.sorted()
            count = sorted.count
            minimum = sorted.first ?? .infinity
            maximum = sorted.last ?? -.infinity
            sum = numbers.reduce(0, +)
            let middle = sorted.count / 2
            if sorted.isEmpty {
                median = 0
                percentile95 = 0
            } else {
                median = sorted.count.isMultiple(of: 2) ? sorted[middle - 1] / 2 + sorted[middle] / 2 : sorted[middle]
                percentile95 = sorted[(sorted.count * 95 + 99) / 100 - 1]
            }
        }
    }

    public struct Frequent: Equatable, Sendable {
        public let text: String
        public let count: Int
    }

    private static let leastCountForPercentile = 20
    private static let longestFrequentText = 40

    public private(set) var valueCount = 0
    public private(set) var emptyCount = 0
    public private(set) var distinctCount = 0
    public private(set) var numbers = Numbers()
    public private(set) var mostFrequent: Frequent?

    public init(of column: JSONTable.Column, in table: JSONTable, rows: some Sequence<Int>) {
        var counts: [String: Int] = [:]
        var amounts: [Double] = []
        for row in rows {
            guard let value = table.value(row: row, column: column), value != .null else {
                emptyCount += 1
                continue
            }
            valueCount += 1
            if case .number(let number) = value, let amount = number.doubleValue, amount.isFinite { amounts.append(amount) }
            counts[value.summaryText, default: 0] += 1
        }
        distinctCount = counts.count
        numbers = Numbers(amounts)
        if let most = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), most.value > 1, counts.count > 1 {
            mostFrequent = Frequent(text: most.key, count: most.value)
        }
    }

    public var text: String {
        var parts = [
            valueCount == 1 ? localized("1 value") : localized("\(Self.shown(valueCount)) values"),
            localized("\(Self.shown(distinctCount)) different")
        ]
        if let mostFrequent {
            let text = mostFrequent.text.count > Self.longestFrequentText
                ? "\(mostFrequent.text.prefix(Self.longestFrequentText))…"
                : mostFrequent.text
            parts.append(localized("most often \(text) (\(Self.shown(mostFrequent.count)) times)"))
        }
        if numbers.count > 0 { parts.append(numbers.text) }
        if emptyCount > 0 { parts.append(localized("\(Self.shown(emptyCount)) empty")) }
        return parts.joined(separator: ", ")
    }

    private static let locale = Locale(identifier: "en_US")

    private static func shown(_ count: Int) -> String {
        count.formatted(.number.locale(locale))
    }
}
