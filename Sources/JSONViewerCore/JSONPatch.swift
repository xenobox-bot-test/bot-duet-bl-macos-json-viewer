public struct JSONPatch: Hashable, Sendable {
    public enum Operation: Hashable, Sendable {
        case add(path: String, value: JSONValue)
        case remove(path: String)
        case replace(path: String, value: JSONValue)
    }

    public private(set) var operations: [Operation] = []

    public init(from left: JSONValue, to right: JSONValue) {
        compare(left, right, at: "")
    }

    public var value: JSONValue {
        .array(operations.map { operation in
            switch operation {
            case .add(let path, let value):
                return JSONPatch.object("add", path, value)
            case .remove(let path):
                return JSONPatch.object("remove", path, nil)
            case .replace(let path, let value):
                return JSONPatch.object("replace", path, value)
            }
        })
    }

    private static func object(_ name: String, _ path: String, _ value: JSONValue?) -> JSONValue {
        var members = [JSONMember(key: "op", value: .string(name)), JSONMember(key: "path", value: .string(path))]
        if let value { members.append(JSONMember(key: "value", value: value)) }
        return .object(members)
    }

    private mutating func compare(_ left: JSONValue, _ right: JSONValue, at path: String) {
        switch (left, right) {
        case (.object(let leftMembers), .object(let rightMembers)):
            compare(leftMembers, rightMembers, at: path)
        case (.array(let leftElements), .array(let rightElements)):
            compare(leftElements, rightElements, at: path)
        default:
            guard !left.isEquivalent(to: right) else { return }
            operations.append(.replace(path: path, value: right))
        }
    }

    private mutating func compare(_ left: [JSONMember], _ right: [JSONMember], at path: String) {
        let leftValues = Dictionary(left.map { ($0.key, $0.value) }) { _, last in last }
        let rightValues = Dictionary(right.map { ($0.key, $0.value) }) { _, last in last }
        var visited: Set<String> = []
        for member in left + right where visited.insert(member.key).inserted {
            let memberPath = "\(path)/\(JSONPatch.escaped(member.key))"
            switch (leftValues[member.key], rightValues[member.key]) {
            case (let leftValue?, let rightValue?):
                compare(leftValue, rightValue, at: memberPath)
            case (nil, let rightValue?):
                operations.append(.add(path: memberPath, value: rightValue))
            case (_, nil):
                operations.append(.remove(path: memberPath))
            }
        }
    }

    private mutating func compare(_ left: [JSONValue], _ right: [JSONValue], at path: String) {
        var leftStart = 0
        var rightStart = 0
        for (leftAnchor, rightAnchor) in JSONDiff.anchors(left, right) + [(left.count, right.count)] {
            let shared = min(leftAnchor - leftStart, rightAnchor - rightStart)
            for offset in 0..<shared {
                compare(left[leftStart + offset], right[rightStart + offset], at: "\(path)/\(rightStart + offset)")
            }
            for _ in (leftStart + shared)..<leftAnchor {
                operations.append(.remove(path: "\(path)/\(rightStart + shared)"))
            }
            for index in (rightStart + shared)..<rightAnchor {
                operations.append(.add(path: "\(path)/\(index)", value: right[index]))
            }
            leftStart = leftAnchor + 1
            rightStart = rightAnchor + 1
        }
    }

    private static func escaped(_ key: String) -> String {
        key.replacing("~", with: "~0").replacing("/", with: "~1")
    }
}
