import Foundation

public extension JSONTable {
    static let groupedNumberLimit = 12

    func grouped(by column: Column, rows: [Int]) -> JSONValue {
        let numbers = numberColumns(besides: column, in: rows)
        var places: [JSONValue: Int] = [:]
        var groups: [(value: JSONValue, rows: [Int])] = []
        for row in rows {
            let value = self.value(row: row, column: column) ?? .null
            if let place = places[value] {
                groups[place].rows.append(row)
            } else {
                places[value] = groups.count
                groups.append((value, [row]))
            }
        }
        let order = groups.indices.sorted { (groups[$1].rows.count, $0) < (groups[$0].rows.count, $1) }
        return .array(order.map { place in
            let group = groups[place]
            let counts = [
                JSONMember(key: column.name, value: group.value),
                JSONMember(key: JSONTable.countName(besides: column), value: JSONTable.number(Double(group.rows.count)))
            ]
            return .object(counts + numbers.map { JSONMember(key: $0.name, value: summary(of: $0, rows: group.rows)) })
        })
    }

    private static func countName(besides column: Column) -> String {
        column.name == "count" ? "rows" : "count"
    }

    private func numberColumns(besides column: Column, in rows: [Int]) -> [Column] {
        let found = columns.lazy.filter { candidate in
            guard candidate != column else { return false }
            var hasNumber = false
            for row in rows {
                switch self.value(row: row, column: candidate) {
                case .number?:
                    hasNumber = true
                case nil, .null?:
                    continue
                case .bool?, .string?, .array?, .object?:
                    return false
                }
            }
            return hasNumber
        }
        return Array(found.prefix(JSONTable.groupedNumberLimit))
    }

    private func summary(of column: Column, rows: [Int]) -> JSONValue {
        let amounts = rows.compactMap { row -> Double? in
            guard case .number(let number)? = self.value(row: row, column: column) else { return nil }
            return number.doubleValue.flatMap { $0.isFinite ? $0 : nil }
        }
        guard !amounts.isEmpty else { return .null }
        let numbers = JSONColumnSummary.Numbers(amounts)
        return .object([
            JSONMember(key: "average", value: JSONTable.number(numbers.average)),
            JSONMember(key: "median", value: JSONTable.number(numbers.median)),
            JSONMember(key: "max", value: JSONTable.number(numbers.maximum)),
            JSONMember(key: "sum", value: JSONTable.number(numbers.sum))
        ])
    }

    private static func number(_ amount: Double) -> JSONValue {
        let rounded = (amount * 1_000).rounded() / 1_000
        guard abs(amount) < 1e15, rounded.isFinite else { return .number(JSONNumber(literal: "\(amount)")) }
        let isWhole = rounded == rounded.rounded()
        return .number(JSONNumber(literal: isWhole ? "\(Int64(rounded))" : "\(rounded)"))
    }
}
