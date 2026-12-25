public struct JSONMatch: Hashable, Sendable {
    public let location: JSONLocation
    public let value: JSONValue

    public init(location: JSONLocation, value: JSONValue) {
        self.location = location
        self.value = value
    }
}

public struct JSONPathError: Error, Hashable, Sendable {
    public let message: String
    public let position: Int

    public init(message: String, position: Int) {
        self.message = message
        self.position = position
    }
}

public struct JSONPathQuery: Hashable, Sendable {
    public let source: String
    let segments: [PathSegment]

    public init(_ source: String) throws {
        self.source = source
        var parser = JSONPathParser(source)
        segments = try parser.parseQuery()
    }

    public func evaluate(_ root: JSONValue, limit: Int = .max) -> [JSONMatch] {
        PathEvaluator(root: root).matches(for: segments, from: JSONMatch(location: .root, value: root), limit: limit)
    }

    public func hasMatch(in root: JSONValue) -> Bool {
        !evaluate(root, limit: 1).isEmpty
    }
}

struct PathSegment: Hashable, Sendable {
    let isRecursive: Bool
    let selectors: [PathSelector]
}

enum PathSelector: Hashable, Sendable {
    case key(String)
    case index(Int)
    case slice(start: Int?, end: Int?, step: Int)
    case wildcard
    case filter(FilterExpression)
}

indirect enum FilterExpression: Hashable, Sendable {
    case exists(FilterOperand)
    case comparison(FilterOperand, ComparisonOperator, FilterOperand)
    case and(FilterExpression, FilterExpression)
    case or(FilterExpression, FilterExpression)
    case not(FilterExpression)
}

enum FilterOperand: Hashable, Sendable {
    case literal(JSONValue)
    case query(startsAtRoot: Bool, segments: [PathSegment])
}

enum ComparisonOperator: String, CaseIterable, Hashable, Sendable {
    case equal = "=="
    case notEqual = "!="
    case lessOrEqual = "<="
    case greaterOrEqual = ">="
    case less = "<"
    case greater = ">"
}
