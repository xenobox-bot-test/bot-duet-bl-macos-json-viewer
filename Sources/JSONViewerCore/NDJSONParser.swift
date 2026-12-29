import Foundation

public struct LogRecord: Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        case json(JSONValue)
        case fields(JSONValue)
        case invalid(JSONParseError)
    }

    public let lineNumber: Int
    public let rawText: String
    public let content: Content

    public init(lineNumber: Int, rawText: String, content: Content) {
        self.lineNumber = lineNumber
        self.rawText = rawText
        self.content = content
    }

    public var value: JSONValue? {
        switch content {
        case .json(let value), .fields(let value):
            return value
        case .invalid:
            return nil
        }
    }

    public var jsonText: String? {
        switch content {
        case .json:
            return rawText
        case .fields(let value):
            return JSONFormatter(style: .compact).string(from: value)
        case .invalid:
            return nil
        }
    }

    public var error: JSONParseError? {
        guard case .invalid(let error) = content else { return nil }
        return error
    }
}

public struct NDJSONParser: Sendable {
    private static let separators = CharacterSet(charactersIn: " \t-:=,|")

    private let parser: JSONParser

    public init(parser: JSONParser = JSONParser()) {
        self.parser = parser
    }

    public func parse(_ text: String) -> [LogRecord] {
        var text = text
        return text.withUTF8 { parse(bytes: $0) { _ in } }
    }

    public func parse(_ data: Data, firstLine: Int = 1, baseOffset: Int = 0) -> [LogRecord] {
        parse(data, firstLine: firstLine, baseOffset: baseOffset) { _ in }
    }

    public func parse(
        _ data: Data,
        firstLine: Int = 1,
        baseOffset: Int = 0,
        onProgress: (_ bytesRead: Int) throws -> Void
    ) rethrows -> [LogRecord] {
        try data.withUnsafeBytes {
            try parse(
                bytes: $0.bindMemory(to: UInt8.self),
                firstLine: firstLine,
                baseOffset: baseOffset,
                onProgress: onProgress
            )
        }
    }

    func parse(
        bytes: UnsafeBufferPointer<UInt8>,
        firstLine: Int = 1,
        baseOffset: Int = 0,
        onProgress: (_ bytesRead: Int) throws -> Void
    ) rethrows -> [LogRecord] {
        var nextReport = ProgressStep.bytes
        var records: [LogRecord] = []
        var lineNumber = firstLine
        var start = 0
        while start < bytes.count {
            let end = bytes[start...].firstIndex(of: Byte.lineFeed) ?? bytes.count
            let record = makeRecord(
                in: bytes,
                from: start,
                to: end,
                lineNumber: lineNumber,
                baseOffset: baseOffset
            )
            if let record { records.append(record) }
            start = end + 1
            lineNumber += 1
            if start >= nextReport {
                nextReport = start + ProgressStep.bytes
                try onProgress(min(start, bytes.count))
            }
        }
        return records
    }

    private func makeRecord(
        in bytes: UnsafeBufferPointer<UInt8>,
        from start: Int,
        to lineEnd: Int,
        lineNumber: Int,
        baseOffset: Int
    ) -> LogRecord? {
        var end = lineEnd
        while end > start, isBlank(bytes[end - 1]) {
            end -= 1
        }
        guard end > start else { return nil }
        let line = UnsafeBufferPointer(rebasing: bytes[start..<end])
        let rawText = String(decoding: line, as: UTF8.self)
        do {
            let value = try parser.parse(bytes: line)
            return LogRecord(lineNumber: lineNumber, rawText: rawText, content: .json(value))
        } catch let error as JSONParseError {
            let fields = LogfmtParser.value(in: line) ?? AccessLogLine.value(in: line)
                ?? SyslogLine.value(in: line, parser: parser) ?? prefixedFields(in: line) ?? trailingFields(in: line)
            if let fields {
                return LogRecord(lineNumber: lineNumber, rawText: rawText, content: .fields(fields))
            }
            let shifted = JSONParseError(
                reason: error.reason,
                offset: error.offset + start + baseOffset,
                line: lineNumber,
                column: error.column
            )
            return LogRecord(lineNumber: lineNumber, rawText: rawText, content: .invalid(shifted))
        } catch {
            return nil
        }
    }

    private func prefixedFields(in line: UnsafeBufferPointer<UInt8>) -> JSONValue? {
        var rest = line
        let service = ServicePrefix(rest)
        if let service { rest = UnsafeBufferPointer(rebasing: rest[service.end...]) }
        let time = TimePrefix(rest)
        if let time { rest = UnsafeBufferPointer(rebasing: rest[time.end...]) }
        guard service != nil || time != nil, let first = rest.first else { return nil }
        let json = first == Byte.leftBrace ? (try? parser.parse(bytes: rest)) : nil
        guard case .object(var members)? = json ?? LogfmtParser.value(in: rest) ?? AccessLogLine.value(in: rest) else { return nil }
        if let time, !members.contains(where: { LogEntry.isTimestampKey($0.key) }) {
            members.insert(JSONMember(key: TimePrefix.key, value: .string(time.text)), at: 0)
        }
        if let service, !members.contains(where: { $0.key == ServicePrefix.key }) {
            members.insert(JSONMember(key: ServicePrefix.key, value: .string(service.text)), at: 0)
        }
        return .object(members)
    }

    private func trailingFields(in line: UnsafeBufferPointer<UInt8>) -> JSONValue? {
        guard line.last == Byte.rightBrace, let start = line.firstIndex(of: Byte.leftBrace), start > 0,
              !isBlank(line[0]), line[0] != Byte.quote else { return nil }
        let text = PlainLogLine(String(decoding: UnsafeBufferPointer(rebasing: line[..<start]), as: UTF8.self))
        guard text.time != nil || (text.timestamp == nil && text.level != nil),
              case .object(var members)? = try? parser.parse(bytes: UnsafeBufferPointer(rebasing: line[start...])),
              !members.isEmpty else { return nil }
        let keys = Set(members.map(\.key))
        var added: [JSONMember] = []
        if let time = text.timestamp, !keys.contains(where: LogEntry.isTimestampKey) {
            added.append(JSONMember(key: TimePrefix.key, value: .string(time)))
        }
        if let level = text.level, !keys.contains(where: LogEntry.isLevelKey) {
            added.append(JSONMember(key: LogEntry.levelKey, value: .string(level.rawValue)))
        }
        let message = text.message.trimmingCharacters(in: NDJSONParser.separators)
        if !message.isEmpty, !keys.contains(where: LogEntry.isMessageKey) {
            added.append(JSONMember(key: LogEntry.messageKey, value: .string(message)))
        }
        members.insert(contentsOf: added, at: 0)
        return .object(members)
    }

    private func isBlank(_ byte: UInt8) -> Bool {
        byte == Byte.space || byte == Byte.tab || byte == Byte.carriageReturn
    }
}
