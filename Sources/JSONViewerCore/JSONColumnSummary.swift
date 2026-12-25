import Foundation

public struct JSONColumnSummary: Equatable, Sendable {
    public struct Numbers: Equatable, Sendable {
        public private(set) var count = 0
        public private(set) var minimum = Double.infinity
        public private(set) var maximum = -Double.infinity
        public private(set) var sum = 0.0

        public var average: Double {
            count == 0 ? 0 : sum / Double(count)
        }

        mutating func add(_ number: Double) {
            count += 1
            minimum = min(minimum, number)
            maximum = max(maximum, number)
            sum += number
        }
    }

    public private(set) var valueCount = 0
    public private(set) var emptyCount = 0
    public private(set) var distinctCount = 0
    public private(set) var numbers = Numbers()

    public init(of column: JSONTable.Column, in table: JSONTable, rows: some Sequence<Int>) {
        var distinct: Set<String> = []
        for row in rows {
            guard let value = table.value(row: row, column: column), value != .null else {
                emptyCount += 1
                continue
            }
            valueCount += 1
            if case .number(let number) = value, let amount = number.doubleValue, amount.isFinite { numbers.add(amount) }
            distinct.insert(value.summaryText)
        }
        distinctCount = distinct.count
    }

    public var text: String {
        var parts = [JSONColumnSummary.counted(valueCount, "value"), "\(distinctCount.formatted(.number.locale(Self.locale))) different"]
        if numbers.count > 0 {
            parts += [
                "min \(Self.shown(numbers.minimum))", "max \(Self.shown(numbers.maximum))",
                "average \(Self.shown(numbers.average))", "sum \(Self.shown(numbers.sum))"
            ]
        }
        if emptyCount > 0 { parts.append("\(emptyCount.formatted(.number.locale(Self.locale))) empty") }
        return parts.joined(separator: ", ")
    }

    private static let locale = Locale(identifier: "en_US")

    private static func counted(_ count: Int, _ noun: String) -> String {
        "\(count.formatted(.number.locale(locale))) \(noun)\(count == 1 ? "" : "s")"
    }

    private static func shown(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...3)).locale(locale))
    }
}
