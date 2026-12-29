import Foundation

public struct JSONTable: Sendable {
    public struct Column: Hashable, Identifiable, Sendable {
        public let path: [String]

        public var id: [String] {
            path
        }

        public var name: String {
            path.isEmpty ? "Value" : path.joined(separator: ".")
        }
    }

    public struct Condition: Hashable, Sendable {
        public let column: Column
        public let value: JSONValue
        public let isEqual: Bool
        public let range: Range<Double>?

        public init(column: Column, value: JSONValue, isEqual: Bool) {
            self.column = column
            self.value = value
            self.isEqual = isEqual
            range = nil
        }

        public init(column: Column, range: Range<Double>) {
            self.column = column
            self.range = range
            value = .null
            isEqual = false
        }

        func isMet(by value: JSONValue) -> Bool {
            guard let range else { return value.isEquivalent(to: self.value) == isEqual }
            guard case .number(let number) = value, let amount = number.doubleValue else { return false }
            return range.contains(amount)
        }
    }

    public static let columnLimit = 100

    public let elements: [JSONValue]
    public let columns: [Column]
    public let hiddenColumnCount: Int

    public init?(_ value: JSONValue) {
        guard case .array(let elements) = value, !elements.isEmpty else { return nil }
        let root = ColumnNode(key: "")
        for element in elements { root.visit(element, depth: 0) }
        let columns = root.columns(at: [])
        self.elements = elements
        self.columns = Array(columns.prefix(JSONTable.columnLimit))
        hiddenColumnCount = columns.count - self.columns.count
    }

    public func value(row: Int, column: Column) -> JSONValue? {
        var value: JSONValue? = elements[row]
        for key in column.path { value = value?[key] }
        if column.path.isEmpty, case .object = value { return nil }
        return value
    }

    public func text(row: Int, column: Column) -> String {
        value(row: row, column: column)?.summaryText ?? ""
    }

    public func order(by column: Column, ascending: Bool, after earlierOrder: [Int]? = nil) -> [Int] {
        let keys = elements.indices.map { SortKey(value(row: $0, column: column)) }
        var places = Array(elements.indices)
        for (place, row) in (earlierOrder ?? []).enumerated() { places[row] = place }
        return elements.indices.sorted { left, right in
            let (first, second) = (keys[left], keys[right])
            if first.rank != second.rank {
                let isEmptyInvolved = max(first.rank, second.rank) >= SortKey.emptyRank
                return isEmptyInvolved || ascending ? first.rank < second.rank : first.rank > second.rank
            }
            if first.number != second.number {
                return ascending ? first.number < second.number : first.number > second.number
            }
            if first.text != second.text {
                return ascending ? first.text < second.text : first.text > second.text
            }
            return places[left] < places[right]
        }
    }

    public func rows(_ rows: some Sequence<Int>, containing query: String) -> [Int] {
        let matcher = KeywordMatcher(query)
        return rows.filter { matcher.matchesScalar(in: elements[$0]) }
    }

    public func rows(_ rows: some Sequence<Int>, meeting conditions: [Condition]) -> [Int] {
        rows.filter { row in
            conditions.allSatisfy { condition in
                condition.isMet(by: value(row: row, column: condition.column) ?? .null)
            }
        }
    }

    public func csv(rows: some Sequence<Int>, columns: [Column]? = nil) -> String {
        let columns = columns ?? self.columns
        var output = columns.map { JSONTable.csvField($0.name) }.joined(separator: ",") + "\r\n"
        let formatter = JSONFormatter(style: .compact)
        for row in rows {
            for (index, column) in columns.enumerated() {
                if index > 0 { output += "," }
                guard let value = value(row: row, column: column), value != .null else { continue }
                output += JSONTable.csvField(value.scalarText ?? formatter.string(from: value))
            }
            output += "\r\n"
        }
        return output
    }

    private static func csvField(_ text: String) -> String {
        let special = [Byte.comma, Byte.quote, Byte.lineFeed, Byte.carriageReturn]
        let needsQuotes = text.utf8.contains(where: special.contains)
        return needsQuotes ? "\"" + text.replacing("\"", with: "\"\"") + "\"" : text
    }
}

private struct SortKey {
    static let emptyRank = 4

    let rank: Int
    let number: Double
    let text: String

    init(_ value: JSONValue?) {
        switch value {
        case .number(let literal)?:
            (rank, number, text) = (0, literal.doubleValue ?? 0, "")
        case .string(let string)?:
            (rank, number, text) = (1, 0, string)
        case .bool(let flag)?:
            (rank, number, text) = (2, flag ? 1 : 0, "")
        case .array(let elements)?:
            (rank, number, text) = (3, Double(elements.count), "")
        case .object(let members)?:
            (rank, number, text) = (3, Double(members.count), "")
        case .null?:
            (rank, number, text) = (SortKey.emptyRank, 0, "")
        case nil:
            (rank, number, text) = (SortKey.emptyRank + 1, 0, "")
        }
    }
}

private final class ColumnNode {
    private static let maximumDepth = 4

    private let key: String
    private var hasValues = false
    private var children: [ColumnNode] = []
    private var indexes: [String: Int] = [:]

    init(key: String) {
        self.key = key
    }

    func visit(_ value: JSONValue, depth: Int) {
        guard case .object(let members) = value, !members.isEmpty, depth < ColumnNode.maximumDepth else {
            if value != .null, depth > 0 || !value.isObject { hasValues = true }
            return
        }
        for (index, member) in members.enumerated() {
            child(named: member.key, near: index).visit(member.value, depth: depth + 1)
        }
    }

    private func child(named key: String, near index: Int) -> ColumnNode {
        if index < children.count, children[index].key == key { return children[index] }
        if let known = indexes[key] { return children[known] }
        let child = ColumnNode(key: key)
        indexes[key] = children.count
        children.append(child)
        return child
    }

    func columns(at path: [String]) -> [JSONTable.Column] {
        let own = hasValues || children.isEmpty ? [JSONTable.Column(path: path)] : []
        return own + children.flatMap { $0.columns(at: path + [$0.key]) }
    }
}

public struct JSONTableSource: Hashable, Identifiable, Sendable {
    static let limit = 50
    private static let maximumDepth = 4
    private static let sampleSize = 100

    public let path: TreePath
    public let location: JSONLocation
    public let count: Int

    public var id: TreePath {
        path
    }

    public static func sources(in root: JSONValue) -> [JSONTableSource] {
        var sources: [JSONTableSource] = []
        var queue: [(path: TreePath, location: JSONLocation, value: JSONValue)] = [([], .root, root)]
        var next = 0
        while next < queue.count, sources.count < limit {
            let (path, location, value) = queue[next]
            next += 1
            switch value {
            case .array(let elements):
                guard elements.prefix(sampleSize).contains(where: \.isObject) else { continue }
                sources.append(JSONTableSource(path: path, location: location, count: elements.count))
            case .object(let members) where path.count < maximumDepth:
                for (index, member) in members.enumerated() where member.value.childCount > 0 {
                    queue.append((path + [index], location.appending(.key(member.key)), member.value))
                }
            case .object, .null, .bool, .number, .string:
                continue
            }
        }
        return sources
    }

    public func value(in root: JSONValue) -> JSONValue? {
        root.value(at: path)
    }
}

extension JSONValue {
    private static let listedItems = 20

    public var isObject: Bool {
        if case .object = self { return true }
        return false
    }

    var summaryText: String {
        if let text = scalarText { return text }
        guard case .array(let elements) = self else { return JSONValue.count(childCount, "field") }
        let texts = elements.prefix(JSONValue.listedItems + 1).compactMap(\.scalarText)
        return texts.count == elements.count ? texts.joined(separator: ", ") : JSONValue.count(elements.count, "item")
    }

    private static func count(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }
}
