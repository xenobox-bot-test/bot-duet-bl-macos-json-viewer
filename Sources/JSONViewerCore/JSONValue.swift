import Foundation

public struct JSONNumber: Hashable, Sendable {
    public let literal: String

    public init(literal: String) {
        self.literal = literal
    }

    public var doubleValue: Double? {
        Double(literal)
    }
}

public struct JSONMember: Hashable, Sendable {
    public let key: String
    public let value: JSONValue

    public init(key: String, value: JSONValue) {
        self.key = key
        self.value = value
    }
}

public enum JSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case number(JSONNumber)
    case string(String)
    case array([JSONValue])
    case object([JSONMember])

    public var isContainer: Bool {
        switch self {
        case .array, .object:
            return true
        case .null, .bool, .number, .string:
            return false
        }
    }

    public var childCount: Int {
        switch self {
        case .array(let elements):
            return elements.count
        case .object(let members):
            return members.count
        case .null, .bool, .number, .string:
            return 0
        }
    }

    public subscript(key: String) -> JSONValue? {
        guard case .object(let members) = self else { return nil }
        return members.last { $0.key == key }?.value
    }

    public subscript(index: Int) -> JSONValue? {
        guard case .array(let elements) = self, elements.indices.contains(index) else { return nil }
        return elements[index]
    }
}
