import Foundation

struct SyslogLine {
    private static let longestName = 255

    private let bytes: UnsafeBufferPointer<UInt8>
    private let parser: JSONParser
    private var index = 0

    private init(bytes: UnsafeBufferPointer<UInt8>, parser: JSONParser) {
        self.bytes = bytes
        self.parser = parser
    }

    static func value(in bytes: UnsafeBufferPointer<UInt8>, parser: JSONParser) -> JSONValue? {
        guard let first = bytes.first, first == Byte.less || isLetterOrDigit(first) else { return nil }
        var line = SyslogLine(bytes: bytes, parser: parser)
        return line.members().map(JSONValue.object)
    }

    private mutating func members() -> [JSONMember]? {
        let priority = readPriority()
        guard priority != nil || bytes[0] != Byte.less else { return nil }
        if priority != nil, index + 1 < bytes.count, bytes[index] == UInt8(ascii: "1"), bytes[index + 1] == Byte.space {
            index += 2
            return numberedMembers(priority: priority)
        }
        let startsWithDigit = index < bytes.count && (Byte.zero...Byte.nine).contains(bytes[index])
        guard let time = readTime(), let host = word(), LogLevel(name: host) == nil,
              let tag = readTag(), tag.pid != nil || !startsWithDigit else { return nil }
        return members(time: time, priority: priority, host: host, process: tag.name, pid: tag.pid)
    }

    private mutating func numberedMembers(priority: Int?) -> [JSONMember]? {
        guard let time = word(), time == "-" || LogTime(time)?.detail == .full,
              let host = word(), let process = word(), let pid = word(), let name = word(),
              let data = readData() else { return nil }
        var added: [JSONMember] = []
        if name != "-" { added.append(JSONMember(key: "msgid", value: .string(name))) }
        if data != "-" { added.append(JSONMember(key: "data", value: .string(data))) }
        return members(time: time, priority: priority, host: host, process: process, pid: pid).map { $0 + added }
    }

    private func members(time: String, priority: Int?, host: String, process: String, pid: String?) -> [JSONMember]? {
        let rest = UnsafeBufferPointer(rebasing: bytes[index...])
        let text = String(decoding: rest, as: UTF8.self)
        let fields = self.fields(in: rest)
        let keys = Set(fields.map(\.key))
        var members: [JSONMember] = []
        if time != "-", !keys.contains(where: LogEntry.isTimestampKey) {
            members.append(JSONMember(key: TimePrefix.key, value: .string(time)))
        }
        if !keys.contains(where: LogEntry.isLevelKey), let level = priority.map(SyslogLine.level) ?? PlainLogLine(text).level {
            members.append(JSONMember(key: LogEntry.levelKey, value: .string(level.rawValue)))
        }
        let number = pid.flatMap { $0 == "-" ? nil : $0 }
        if fields.isEmpty {
            let source = process == "-" ? "" : number.map { "\(process)[\($0)]: " } ?? "\(process): "
            members.append(JSONMember(key: LogEntry.messageKey, value: .string(source + text)))
        }
        for (key, value) in [("host", host), ("process", process)] where value != "-" && !keys.contains(key) {
            members.append(JSONMember(key: key, value: .string(value)))
        }
        if let number, !keys.contains("pid") {
            let isPlainNumber = number.utf8.allSatisfy { (Byte.zero...Byte.nine).contains($0) }
                && (number == "0" || !number.hasPrefix("0"))
            members.append(JSONMember(key: "pid", value: isPlainNumber ? .number(JSONNumber(literal: number)) : .string(number)))
        }
        return members + fields
    }

    private func fields(in rest: UnsafeBufferPointer<UInt8>) -> [JSONMember] {
        let json = rest.first == Byte.leftBrace ? (try? parser.parse(bytes: rest)) : nil
        guard case .object(let members)? = json ?? LogfmtParser.value(in: rest) else { return [] }
        return members
    }

    private mutating func readPriority() -> Int? {
        guard bytes[0] == Byte.less, let end = bytes.prefix(5).firstIndex(of: Byte.greater), end > 1,
              let priority = Int(text(1..<end)), (0...191).contains(priority) else { return nil }
        index = end + 1
        return priority
    }

    private mutating func readTime() -> String? {
        guard let range = LogLineScanner(bytes: bytes).timestamp(at: index), range.lowerBound == index else { return nil }
        let time = text(range)
        guard let detail = LogTime(time)?.detail, detail != .clock,
              range.upperBound < bytes.count, bytes[range.upperBound] == Byte.space else { return nil }
        index = range.upperBound
        skipSpaces()
        return time
    }

    private mutating func readTag() -> (name: String, pid: String?)? {
        let start = index
        while index < bytes.count, SyslogLine.isTagByte(bytes[index]) { index += 1 }
        guard index > start, index < bytes.count else { return nil }
        let name = text(start..<index)
        var pid: String?
        if bytes[index] == Byte.leftBracket {
            let first = index + 1
            index = first
            while index < bytes.count, (Byte.zero...Byte.nine).contains(bytes[index]) { index += 1 }
            guard index > first, index < bytes.count, bytes[index] == Byte.rightBracket else { return nil }
            pid = text(first..<index)
            index += 1
        }
        guard index < bytes.count, bytes[index] == Byte.colon else { return nil }
        index += 1
        guard index == bytes.count || bytes[index] == Byte.space else { return nil }
        skipSpaces()
        return (name, pid)
    }

    private mutating func readData() -> String? {
        guard index < bytes.count else { return nil }
        guard bytes[index] == Byte.leftBracket else { return word() }
        let start = index
        var isQuoted = false
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if isQuoted, byte == Byte.backslash {
                index = min(index + 1, bytes.count)
            } else if byte == Byte.quote {
                isQuoted.toggle()
            } else if !isQuoted, byte == Byte.rightBracket, index == bytes.count || bytes[index] != Byte.leftBracket {
                let data = text(start..<index)
                skipSpaces()
                return data
            }
        }
        return nil
    }

    private mutating func word() -> String? {
        let start = index
        while index < bytes.count, bytes[index] != Byte.space { index += 1 }
        guard index > start, index - start <= SyslogLine.longestName else { return nil }
        let word = text(start..<index)
        skipSpaces()
        return word
    }

    private mutating func skipSpaces() {
        while index < bytes.count, bytes[index] == Byte.space { index += 1 }
    }

    private func text(_ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
    }

    private static func level(of priority: Int) -> LogLevel {
        switch priority % 8 {
        case 0...2:
            return .fatal
        case 3:
            return .error
        case 4:
            return .warning
        case 7:
            return .debug
        default:
            return .info
        }
    }

    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        (Byte.zero...Byte.nine).contains(byte) || (0x41...0x5A).contains(byte & 0xDF)
    }

    private static func isTagByte(_ byte: UInt8) -> Bool {
        isLetterOrDigit(byte) || [Byte.minus, Byte.underscore, Byte.period, Byte.slash, Byte.at].contains(byte)
    }
}
