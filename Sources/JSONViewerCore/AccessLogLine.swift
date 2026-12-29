import Foundation

struct AccessLogLine {
    private static let longestTime = 40
    private static let methods: Set<String> = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS", "CONNECT", "TRACE"]

    private let bytes: UnsafeBufferPointer<UInt8>
    private var index = 0

    private init(bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
    }

    static func value(in bytes: UnsafeBufferPointer<UInt8>) -> JSONValue? {
        var line = AccessLogLine(bytes: bytes)
        return line.members().map(JSONValue.object)
    }

    private mutating func members() -> [JSONMember]? {
        guard let names = self.names(), let time = self.time(), let request = quoted(),
              let status = word().flatMap(AccessLogLine.status), let size = word(),
              size == "-" || size.utf8.allSatisfy({ (Byte.zero...Byte.nine).contains($0) }) else { return nil }
        let referrer = quoted()
        let agent = quoted()
        let parts = AccessLogLine.parts(of: request)
        var members = [
            JSONMember(key: TimePrefix.key, value: .string(time)),
            JSONMember(key: LogEntry.levelKey, value: .string(AccessLogLine.level(of: status).rawValue)),
            JSONMember(
                key: LogEntry.messageKey,
                value: .string("\(parts.map { "\($0.method) \($0.path)" } ?? request) \(status)")
            ),
        ]
        let texts: [(String, String?)] = [
            ("host", names.count == 4 ? names[0] : nil),
            ("client", names[names.count - 3]),
            ("user", names[names.count - 1]),
            ("method", parts?.method),
            ("path", parts?.path),
            ("protocol", parts?.version),
        ]
        members += texts.compactMap { AccessLogLine.member($0.0, $0.1) }
        members.append(JSONMember(key: "status", value: .number(JSONNumber(literal: "\(status)"))))
        if size != "-" {
            members.append(JSONMember(key: "bytes", value: .number(JSONNumber(literal: AccessLogLine.number(size)))))
        }
        members += [AccessLogLine.member("referrer", referrer), AccessLogLine.member("agent", agent)].compactMap { $0 }
        return members + rest(besides: Set(members.map(\.key)))
    }

    private mutating func names() -> [String]? {
        var names: [String] = []
        while names.count < 4, let name = word() {
            names.append(name)
            if index < bytes.count, bytes[index] == Byte.leftBracket { return names.count >= 3 ? names : nil }
        }
        return nil
    }

    private mutating func time() -> String? {
        guard index < bytes.count, bytes[index] == Byte.leftBracket else { return nil }
        let start = index + 1
        guard let end = bytes[start...].prefix(AccessLogLine.longestTime).firstIndex(of: Byte.rightBracket) else { return nil }
        let time = text(start..<end)
        guard LogTime(time)?.detail == .full else { return nil }
        index = end + 1
        skipBlanks()
        return time
    }

    private mutating func rest(besides known: Set<String>) -> [JSONMember] {
        guard index < bytes.count else { return [] }
        let rest = UnsafeBufferPointer(rebasing: bytes[index...])
        if let fields = LogfmtParser.fields(in: rest), !fields.contains(where: { known.contains($0.key) }) { return fields }
        return [JSONMember(key: "other", value: .string(String(decoding: rest, as: UTF8.self)))]
    }

    private mutating func word() -> String? {
        let start = index
        while index < bytes.count, !isBlank(bytes[index]) { index += 1 }
        guard index > start else { return nil }
        let word = text(start..<index)
        skipBlanks()
        return word
    }

    private mutating func quoted() -> String? {
        guard index < bytes.count, bytes[index] == Byte.quote else { return nil }
        var content: [UInt8] = []
        var position = index + 1
        while position < bytes.count, bytes[position] != Byte.quote {
            let isEscaped = bytes[position] == Byte.backslash && position + 1 < bytes.count
                && (bytes[position + 1] == Byte.quote || bytes[position + 1] == Byte.backslash)
            if isEscaped { position += 1 }
            content.append(bytes[position])
            position += 1
        }
        guard position < bytes.count else { return nil }
        index = position + 1
        skipBlanks()
        return String(decoding: content, as: UTF8.self)
    }

    private mutating func skipBlanks() {
        while index < bytes.count, isBlank(bytes[index]) { index += 1 }
    }

    private func isBlank(_ byte: UInt8) -> Bool {
        byte == Byte.space || byte == Byte.tab
    }

    private func text(_ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
    }

    private static func parts(of request: String) -> (method: String, path: String, version: String?)? {
        let words = request.split(separator: " ")
        guard words.count >= 2, methods.contains(String(words[0])) else { return nil }
        let version = words.count > 2 && words[words.count - 1].hasPrefix("HTTP/") ? String(words[words.count - 1]) : nil
        let path = words.dropFirst().dropLast(version == nil ? 0 : 1).joined(separator: " ")
        return (String(words[0]), path, version)
    }

    private static func status(_ word: String) -> Int? {
        guard word.utf8.count == 3, let status = Int(word), (100...599).contains(status) else { return nil }
        return status
    }

    private static func level(of status: Int) -> LogLevel {
        switch status {
        case 500...:
            return .error
        case 400...:
            return .warning
        default:
            return .info
        }
    }

    private static func number(_ digits: String) -> String {
        let number = digits.drop { $0 == "0" }
        return number.isEmpty ? "0" : String(number)
    }

    private static func member(_ key: String, _ text: String?) -> JSONMember? {
        guard let text, !text.isEmpty, text != "-" else { return nil }
        return JSONMember(key: key, value: .string(text))
    }
}
