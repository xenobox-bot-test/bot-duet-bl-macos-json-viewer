public struct JSONSizes: Hashable, Sendable {
    public struct Item: Hashable, Sendable, Identifiable {
        public let position: Int
        public let component: PathComponent
        public let byteCount: Int
        public let childCount: Int?

        public var id: Int {
            position
        }
    }

    public static let itemLimit = 100

    public let byteCount: Int
    public let childCount: Int
    public let items: [Item]

    public init(of value: JSONValue, limit: Int = JSONSizes.itemLimit) {
        var items: [Item] = []
        var total = 2 + max(value.childCount - 1, 0)
        switch value {
        case .array(let elements):
            items.reserveCapacity(elements.count)
            for (position, element) in elements.enumerated() {
                let size = element.compactByteCount
                total += size
                items.append(Item(position: position, component: .index(position), byteCount: size, childCount: element.countIfContainer))
            }
        case .object(let members):
            for (position, member) in members.enumerated() {
                let size = member.compactByteCount
                total += size
                items.append(Item(position: position, component: .key(member.key), byteCount: size, childCount: member.value.countIfContainer))
            }
        case .null, .bool, .number, .string:
            total = value.compactByteCount
        }
        byteCount = total
        childCount = items.count
        self.items = Array(items.sorted { ($1.byteCount, $0.position) < ($0.byteCount, $1.position) }.prefix(limit))
    }
}

extension JSONValue {
    public var compactByteCount: Int {
        switch self {
        case .null, .bool(true):
            return 4
        case .bool(false):
            return 5
        case .number(let number):
            return number.literal.utf8.count
        case .string(let text):
            return JSONValue.quotedByteCount(text)
        case .array(let elements):
            return elements.reduce(2 + max(elements.count - 1, 0)) { $0 + $1.compactByteCount }
        case .object(let members):
            return members.reduce(2 + max(members.count - 1, 0)) { $0 + $1.compactByteCount }
        }
    }

    fileprivate var countIfContainer: Int? {
        isContainer ? childCount : nil
    }

    fileprivate static func quotedByteCount(_ text: String) -> Int {
        text.utf8.reduce(2) { count, byte in
            switch byte {
            case Byte.quote, Byte.backslash, Byte.lineFeed, Byte.carriageReturn, Byte.tab, 0x08, 0x0C:
                return count + 2
            case 0..<Byte.space:
                return count + 6
            default:
                return count + 1
            }
        }
    }
}

extension JSONMember {
    fileprivate var compactByteCount: Int {
        JSONValue.quotedByteCount(key) + 1 + value.compactByteCount
    }
}
