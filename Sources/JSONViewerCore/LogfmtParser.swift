import Foundation

struct LogfmtParser {
    private static let leastFields = 2

    private let bytes: UnsafeBufferPointer<UInt8>
    private var index = 0

    private init(bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
    }

    static func value(in bytes: UnsafeBufferPointer<UInt8>) -> JSONValue? {
        guard let first = bytes.first, isKeyByte(first) else { return nil }
        var parser = LogfmtParser(bytes: bytes)
        guard let members = parser.members(), members.count >= leastFields,
              members.contains(where: { LogEntry.hasKnownKey($0.key) }) else { return nil }
        return .object(members)
    }

    static func fields(in bytes: UnsafeBufferPointer<UInt8>) -> [JSONMember]? {
        var parser = LogfmtParser(bytes: bytes)
        return parser.members()
    }

    private mutating func members() -> [JSONMember]? {
        var members: [JSONMember] = []
        while index < bytes.count {
            let start = index
            while index < bytes.count, LogfmtParser.isKeyByte(bytes[index]) { index += 1 }
            guard index > start, index < bytes.count, bytes[index] == Byte.equals else { return nil }
            let key = text(start..<index)
            index += 1
            guard let value = readValue() else { return nil }
            members.append(JSONMember(key: key, value: value))
            guard index == bytes.count || isBlank(bytes[index]) else { return nil }
            while index < bytes.count, isBlank(bytes[index]) { index += 1 }
        }
        return members
    }

    private mutating func readValue() -> JSONValue? {
        if index < bytes.count, bytes[index] == Byte.quote { return readQuoted().map(JSONValue.string) }
        let start = index
        while index < bytes.count, !isBlank(bytes[index]) {
            guard bytes[index] != Byte.quote, bytes[index] >= Byte.space else { return nil }
            index += 1
        }
        let word = UnsafeBufferPointer(rebasing: bytes[start..<index])
        let text = String(decoding: word, as: UTF8.self)
        switch text {
        case "true":
            return .bool(true)
        case "false":
            return .bool(false)
        default:
            guard let first = word.first, first == Byte.minus || (Byte.zero...Byte.nine).contains(first),
                  case .number(let number)? = try? JSONParser().parse(bytes: word) else { return .string(text) }
            return .number(number)
        }
    }

    private mutating func readQuoted() -> String? {
        index += 1
        var content: [UInt8] = []
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if byte == Byte.quote { return String(decoding: content, as: UTF8.self) }
            guard byte == Byte.backslash else {
                content.append(byte)
                continue
            }
            guard index < bytes.count else { return nil }
            switch bytes[index] {
            case UInt8(ascii: "n"):
                content.append(Byte.lineFeed)
            case UInt8(ascii: "t"):
                content.append(Byte.tab)
            case UInt8(ascii: "r"):
                content.append(Byte.carriageReturn)
            case Byte.quote, Byte.backslash:
                content.append(bytes[index])
            default:
                content.append(Byte.backslash)
                content.append(bytes[index])
            }
            index += 1
        }
        return nil
    }

    private func text(_ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
    }

    private func isBlank(_ byte: UInt8) -> Bool {
        byte == Byte.space || byte == Byte.tab
    }

    private static func isKeyByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), Byte.zero...Byte.nine,
             Byte.underscore, Byte.period, Byte.minus, Byte.slash, UInt8(ascii: "@"):
            return true
        default:
            return false
        }
    }
}
