public struct JSONChange: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case added
        case removed
        case changed

        var sign: String {
            switch self {
            case .added:
                return "+"
            case .removed:
                return "-"
            case .changed:
                return "~"
            }
        }
    }

    public let id: Int
    public let kind: Kind
    public let location: JSONLocation
    public let leftPlace: JSONLocation
    public let left: JSONValue?
    public let right: JSONValue?

    public var leftLocation: JSONLocation? {
        left == nil ? nil : leftPlace
    }
}

public struct JSONDiff: Hashable, Sendable {
    public private(set) var changes: [JSONChange] = []
    private var counts: [JSONChange.Kind: Int] = [:]
    private let matchesByID: Bool

    public init(left: JSONValue, right: JSONValue, matchesByID: Bool = false) {
        self.matchesByID = matchesByID
        compare(left, right, at: DiffPlace(location: .root))
    }

    public func count(of kind: JSONChange.Kind) -> Int {
        counts[kind, default: 0]
    }

    public func changes(
        hiding kinds: Set<JSONChange.Kind>,
        ignoring keys: Set<String> = [],
        containing query: String = ""
    ) -> [JSONChange] {
        let shown = kinds.isEmpty && keys.isEmpty ? changes : changes.filter { change in
            !kinds.contains(change.kind) && (keys.isEmpty || !change.location.hasKey(in: keys))
        }
        guard !query.isEmpty else { return shown }
        let matcher = KeywordMatcher(query)
        return shown.filter { change in
            matcher.matches(change.location.description)
                || change.left.map(matcher.matchesScalar) == true
                || change.right.map(matcher.matchesScalar) == true
        }
    }

    public static func text(of changes: [JSONChange]) -> String {
        let formatter = JSONFormatter(style: .compact)
        return changes.map { change in
            let values = [change.left, change.right].compactMap { $0.map(formatter.string(from:)) }
            return "\(change.kind.sign) \(change.location): \(values.joined(separator: " → "))\n"
        }.joined()
    }

    private mutating func record(
        _ kind: JSONChange.Kind,
        at place: DiffPlace,
        left: JSONValue?,
        right: JSONValue?
    ) {
        counts[kind, default: 0] += 1
        changes.append(JSONChange(
            id: changes.count,
            kind: kind,
            location: place.location,
            leftPlace: place.leftLocation,
            left: left,
            right: right
        ))
    }

    private mutating func compare(_ left: JSONValue, _ right: JSONValue, at place: DiffPlace) {
        switch (left, right) {
        case (.object(let leftMembers), .object(let rightMembers)):
            compare(leftMembers, rightMembers, at: place)
        case (.array(let leftElements), .array(let rightElements)):
            compare(leftElements, rightElements, at: place)
        default:
            guard !left.isEquivalent(to: right) else { return }
            record(.changed, at: place, left: left, right: right)
        }
    }

    private mutating func compare(_ left: [JSONMember], _ right: [JSONMember], at place: DiffPlace) {
        let leftValues = Dictionary(left.map { ($0.key, $0.value) }) { _, last in last }
        let rightValues = Dictionary(right.map { ($0.key, $0.value) }) { _, last in last }
        var visited: Set<String> = []
        for member in left where visited.insert(member.key).inserted {
            let memberPlace = place.member(member.key)
            guard let leftValue = leftValues[member.key] else { continue }
            if let rightValue = rightValues[member.key] {
                compare(leftValue, rightValue, at: memberPlace)
            } else {
                record(.removed, at: memberPlace, left: leftValue, right: nil)
            }
        }
        for member in right where visited.insert(member.key).inserted {
            record(.added, at: place.member(member.key), left: nil, right: rightValues[member.key])
        }
    }

    private mutating func compare(_ left: [JSONValue], _ right: [JSONValue], at place: DiffPlace) {
        if matchesByID, let identified = IdentifiedElements(left, right) {
            compare(left, right, identified, at: place)
            return
        }
        var leftStart = 0
        var rightStart = 0
        for (leftAnchor, rightAnchor) in JSONDiff.anchors(left, right) + [(left.count, right.count)] {
            let shared = min(leftAnchor - leftStart, rightAnchor - rightStart)
            for offset in 0..<shared {
                let index = rightStart + offset
                compare(left[leftStart + offset], right[index], at: place.element(index, left: leftStart + offset))
            }
            for index in (leftStart + shared)..<leftAnchor {
                record(.removed, at: place.element(index, left: index), left: left[index], right: nil)
            }
            for index in (rightStart + shared)..<rightAnchor {
                record(.added, at: place.element(index, left: leftAnchor), left: nil, right: right[index])
            }
            leftStart = leftAnchor + 1
            rightStart = rightAnchor + 1
        }
    }

    private mutating func compare(
        _ left: [JSONValue],
        _ right: [JSONValue],
        _ identified: IdentifiedElements,
        at place: DiffPlace
    ) {
        var positions = identified.rightPositions
        for (index, element) in left.enumerated() {
            if let position = positions.removeValue(forKey: identified.leftIDs[index]) {
                compare(element, right[position], at: place.element(position, left: index))
            } else {
                record(.removed, at: place.element(index, left: index), left: element, right: nil)
            }
        }
        for position in positions.values.sorted() {
            record(.added, at: place.element(position, left: min(position, left.count)), left: nil, right: right[position])
        }
    }

    static func anchors(_ left: [JSONValue], _ right: [JSONValue]) -> [(Int, Int)] {
        SequenceAligner(left: left.map(\.hashValue), right: right.map(\.hashValue))
            .pairs()
            .filter { left[$0.left] == right[$0.right] }
            .map { ($0.left, $0.right) }
    }
}

private struct DiffPlace {
    let location: JSONLocation
    private let movedFrom: JSONLocation?

    init(location: JSONLocation, movedFrom: JSONLocation? = nil) {
        self.location = location
        self.movedFrom = movedFrom
    }

    var leftLocation: JSONLocation {
        movedFrom ?? location
    }

    func member(_ key: String) -> DiffPlace {
        DiffPlace(location: location.appending(.key(key)), movedFrom: movedFrom?.appending(.key(key)))
    }

    func element(_ index: Int, left leftIndex: Int) -> DiffPlace {
        let isMoved = movedFrom != nil || index != leftIndex
        return DiffPlace(
            location: location.appending(.index(index)),
            movedFrom: isMoved ? leftLocation.appending(.index(leftIndex)) : nil
        )
    }
}

private struct IdentifiedElements {
    private static let keys = ["id", "_id", "ID", "Id", "uuid", "guid", "key", "name"]

    let leftIDs: [JSONValue]
    let rightPositions: [JSONValue: Int]

    init?(_ left: [JSONValue], _ right: [JSONValue]) {
        guard !left.isEmpty, !right.isEmpty else { return nil }
        let pairs = IdentifiedElements.keys.lazy.compactMap { key in
            IdentifiedElements.distinctIDs(key, in: left).flatMap { leftIDs in
                IdentifiedElements.distinctIDs(key, in: right).map { (left: leftIDs, right: $0) }
            }
        }
        guard let ids = pairs.first else { return nil }
        leftIDs = ids.left
        rightPositions = Dictionary(uniqueKeysWithValues: zip(ids.right, ids.right.indices))
    }

    private static func distinctIDs(_ key: String, in elements: [JSONValue]) -> [JSONValue]? {
        var seen: Set<JSONValue> = []
        var ids: [JSONValue] = []
        for element in elements {
            guard case .object = element, let id = element[key], !id.isContainer, id != .null,
                  seen.insert(id).inserted else { return nil }
            ids.append(id)
        }
        return ids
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
        case .json(let value), .commentedJSON(let value):
            return value
        case .lines(let records):
            return .array(records.map { $0.value ?? .string($0.rawText) })
        }
    }
}
