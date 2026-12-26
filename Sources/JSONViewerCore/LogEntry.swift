import Foundation

public enum LogLevel: String, CaseIterable, Hashable, Sendable, Identifiable {
    case trace
    case debug
    case info
    case warning
    case error
    case fatal

    public var id: String {
        rawValue
    }

    public init?(name: String) {
        switch name.lowercased() {
        case "trace", "verbose":
            self = .trace
        case "debug":
            self = .debug
        case "info", "information", "notice":
            self = .info
        case "warn", "warning":
            self = .warning
        case "error", "err":
            self = .error
        case "fatal", "critical", "crit", "panic", "alert", "emergency", "emerg":
            self = .fatal
        default:
            return nil
        }
    }

    public init?(number: Double) {
        switch number {
        case 10..<20:
            self = .trace
        case 20..<30:
            self = .debug
        case 30..<40:
            self = .info
        case 40..<50:
            self = .warning
        case 50..<60:
            self = .error
        case 60...:
            self = .fatal
        default:
            return nil
        }
    }

    init?(value: JSONValue) {
        switch value {
        case .string(let name):
            self.init(name: name)
        case .number(let number):
            guard let number = number.doubleValue else { return nil }
            self.init(number: number)
        case .null, .bool, .array, .object:
            return nil
        }
    }
}

public struct LogEntry: Identifiable, Hashable, Sendable {
    private static let levelKeys = ["level", "severity", "lvl", "loglevel", "levelname", "log.level"]
    private static let messageKeys = ["message", "msg", "text", "event"]
    private static let timestampKeys = ["timestamp", "time", "ts", "@timestamp", "date"]

    public private(set) var record: LogRecord
    public private(set) var source = 0
    public let level: LogLevel?
    public let timestamp: String?
    public let time: LogTime?
    public let message: String
    public let isContinuation: Bool
    private let isInTimestampedText: Bool

    public var id: Int {
        record.lineNumber
    }

    public init(record: LogRecord) {
        self.init(record: record, after: nil)
    }

    public init(record: LogRecord, after previous: LogEntry?) {
        self.record = record
        guard let value = record.value, case .object = value else {
            let line = PlainLogLine(record.rawText)
            timestamp = line.timestamp
            time = line.timestamp == nil ? previous?.time : line.time
            message = line.message
            if let previous, line.timestamp == nil, line.level == nil,
               line.isIndented || previous.isInTimestampedText {
                level = previous.level
                isContinuation = true
                isInTimestampedText = previous.isInTimestampedText
            } else {
                level = line.level
                isContinuation = false
                isInTimestampedText = line.timestamp != nil
            }
            return
        }
        isContinuation = false
        level = LogEntry.levelKeys.lazy
            .compactMap { value[$0] }
            .compactMap(LogLevel.init(value:))
            .first
        let timestamp = LogEntry.firstText(for: LogEntry.timestampKeys, in: value)
        self.timestamp = timestamp
        if case .fields = record.content {
            isInTimestampedText = timestamp != nil
        } else {
            isInTimestampedText = false
        }
        time = timestamp.flatMap { LogTime($0) } ?? previous?.time
        message = LogEntry.firstText(for: LogEntry.messageKeys, in: value) ?? record.rawText
    }

    public static func entries(from records: [LogRecord], after previous: LogEntry? = nil) -> [LogEntry] {
        var entries: [LogEntry] = []
        entries.reserveCapacity(records.count)
        for record in records {
            entries.append(LogEntry(record: record, after: entries.last ?? previous))
        }
        return entries
    }

    func placed(atLine line: Int, source: Int) -> LogEntry {
        var entry = self
        entry.record = LogRecord(lineNumber: line, rawText: record.rawText, content: record.content)
        entry.source = source
        return entry
    }

    static func hasKnownKey(_ key: String) -> Bool {
        isLevelKey(key) || isMessageKey(key) || isTimestampKey(key)
    }

    static let levelKey = "level"
    static let messageKey = "message"

    static func isLevelKey(_ key: String) -> Bool {
        levelKeys.contains(key)
    }

    static func isMessageKey(_ key: String) -> Bool {
        messageKeys.contains(key)
    }

    static func isTimestampKey(_ key: String) -> Bool {
        timestampKeys.contains(key)
    }

    static func shownKeys(in value: JSONValue) -> Set<String> {
        let level = levelKeys.first { value[$0].flatMap(LogLevel.init(value:)) != nil }
        let texts = [timestampKeys, messageKeys].map { keys in
            keys.first { firstText(for: [$0], in: value) != nil }
        }
        return Set([level] + texts).reduce(into: []) { keys, key in
            if let key { keys.insert(key) }
        }
    }

    private static func firstText(for keys: [String], in value: JSONValue) -> String? {
        for key in keys {
            switch value[key] {
            case .string(let text)?:
                return text
            case .number(let number)?:
                return number.literal
            default:
                continue
            }
        }
        return nil
    }
}
