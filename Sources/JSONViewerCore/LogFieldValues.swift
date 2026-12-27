public struct LogFieldValues: Sendable {
    public struct Item: Hashable, Identifiable, Sendable {
        public let value: JSONValue
        public let count: Int

        public var id: JSONValue {
            value
        }
    }

    public static let limit = 100

    public let items: [Item]
    public let distinctCount: Int
    public let lineCount: Int
    public let numbers: JSONColumnSummary.Numbers

    public init(of field: LogField, in entries: [LogEntry]) {
        self.init(entries.lazy.map { field.value(in: $0) })
    }

    public init(of column: JSONTable.Column, in table: JSONTable, rows: [Int]) {
        self.init(rows.lazy.map { table.value(row: $0, column: column) ?? .null })
    }

    private init(_ values: some Sequence<JSONValue?>) {
        var indexes: [JSONValue: Int] = [:]
        var found: [(value: JSONValue, count: Int)] = []
        var amounts: [Double] = []
        for case let value? in values where !value.isContainer {
            if case .number(let number) = value, let amount = number.doubleValue, amount.isFinite { amounts.append(amount) }
            if let index = indexes[value] {
                found[index].count += 1
            } else {
                indexes[value] = found.count
                found.append((value, 1))
            }
        }
        numbers = JSONColumnSummary.Numbers(amounts)
        distinctCount = found.count
        lineCount = found.reduce(0) { $0 + $1.count }
        items = found.enumerated()
            .sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }
            .prefix(LogFieldValues.limit)
            .map { Item(value: $0.element.value, count: $0.element.count) }
    }
}

extension LogField {
    public func condition(_ value: JSONValue, isEqual: Bool = true) -> String? {
        JSONLocation(components: path.map(PathComponent.key)).condition(value, isEqual: isEqual)
    }

    public func condition(atLeast amount: Double) -> String {
        let literal = Int64(exactly: amount).map(String.init) ?? "\(amount)"
        return "@\(JSONLocation(components: path.map(PathComponent.key)).description.dropFirst()) >= \(literal)"
    }
}

extension JSONLocation {
    public func condition(_ value: JSONValue, isEqual: Bool = true) -> String? {
        guard !components.isEmpty, let literal = JSONLocation.literal(value) else { return nil }
        return "@\(description.dropFirst()) \(isEqual ? "==" : "!=") \(literal)"
    }

    private static func literal(_ value: JSONValue) -> String? {
        guard case .string(let text) = value else { return value.scalarText }
        return "'" + text.replacing("\\", with: "\\\\").replacing("'", with: "\\'") + "'"
    }
}
