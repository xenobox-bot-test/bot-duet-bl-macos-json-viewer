public struct JSONChange: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case added
        case removed
        case changed
    }

    public let id: Int
    public let kind: Kind
    public let location: JSONLocation
    public let left: JSONValue?
    public let right: JSONValue?
}

public struct JSONDiff: Hashable, Sendable {
    public private(set) var changes: [JSONChange] = []
    private var counts: [JSONChange.Kind: Int] = [:]

    public init(left: JSONValue, right: JSONValue) {
        compare(left, right, at: .root)
    }

    public func count(of kind: JSONChange.Kind) -> Int {
        counts[kind, default: 0]
    }

    public func changes(hiding kinds: Set<JSONChange.Kind>) -> [JSONChange] {
        kinds.isEmpty ? changes : changes.filter { !kinds.contains($0.kind) }
    }

    private mutating func record(
        _ kind: JSONChange.Kind,
        at location: JSONLocation,
        left: JSONValue?,
        right: JSONValue?
    ) {
        counts[kind, default: 0] += 1
        changes.append(JSONChange(id: changes.count, kind: kind, location: location, left: left, right: right))
    }

    private mutating func compare(_ left: JSONValue, _ right: JSONValue, at location: JSONLocation) {
        switch (left, right) {
        case (.object(let leftMembers), .object(let rightMembers)):
            compare(leftMembers, rightMembers, at: location)
        case (.array(let leftElements), .array(let rightElements)):
            compare(leftElements, rightElements, at: location)
        default:
            guard !left.isEquivalent(to: right) else { return }
            record(.changed, at: location, left: left, right: right)
        }
    }

    private mutating func compare(_ left: [JSONMember], _ right: [JSONMember], at location: JSONLocation) {
        let leftValues = Dictionary(left.map { ($0.key, $0.value) }) { _, last in last }
        let rightValues = Dictionary(right.map { ($0.key, $0.value) }) { _, last in last }
        var visited: Set<String> = []
        for member in left where visited.insert(member.key).inserted {
            let memberLocation = location.appending(.key(member.key))
            guard let leftValue = leftValues[member.key] else { continue }
            if let rightValue = rightValues[member.key] {
                compare(leftValue, rightValue, at: memberLocation)
            } else {
                record(.removed, at: memberLocation, left: leftValue, right: nil)
            }
        }
        for member in right where visited.insert(member.key).inserted {
            record(.added, at: location.appending(.key(member.key)), left: nil, right: rightValues[member.key])
        }
    }

    private mutating func compare(_ left: [JSONValue], _ right: [JSONValue], at location: JSONLocation) {
        var leftStart = 0
        var rightStart = 0
        for (leftAnchor, rightAnchor) in JSONDiff.anchors(left, right) + [(left.count, right.count)] {
            let shared = min(leftAnchor - leftStart, rightAnchor - rightStart)
            for offset in 0..<shared {
                let index = rightStart + offset
                compare(left[leftStart + offset], right[index], at: location.appending(.index(index)))
            }
            for index in (leftStart + shared)..<leftAnchor {
                record(.removed, at: location.appending(.index(index)), left: left[index], right: nil)
            }
            for index in (rightStart + shared)..<rightAnchor {
                record(.added, at: location.appending(.index(index)), left: nil, right: right[index])
            }
            leftStart = leftAnchor + 1
            rightStart = rightAnchor + 1
        }
    }

    private static func anchors(_ left: [JSONValue], _ right: [JSONValue]) -> [(Int, Int)] {
        SequenceAligner(left: left.map(\.hashValue), right: right.map(\.hashValue))
            .pairs()
            .filter { left[$0.left] == right[$0.right] }
            .map { ($0.left, $0.right) }
    }
}

extension JSONValue {
    func isEquivalent(to other: JSONValue) -> Bool {
        if case .number(let first) = self, case .number(let second) = other {
            return first.isEquivalent(to: second)
        }
        return self == other
    }
}

extension JSONNumber {
    func isEquivalent(to other: JSONNumber) -> Bool {
        if literal == other.literal { return true }
        if let first = Int(literal), let second = Int(other.literal) { return first == second }
        return doubleValue == other.doubleValue
    }
}

extension ViewerDocument {
    public var rootValue: JSONValue {
        switch self {
        case .json(let value):
            return value
        case .lines(let records):
            return .array(records.map { $0.value ?? .string($0.rawText) })
        }
    }
}
