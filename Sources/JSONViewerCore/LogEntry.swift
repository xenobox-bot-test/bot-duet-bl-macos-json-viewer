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
    private static let plainTextScanLength = 80

    public let record: LogRecord
    public let level: LogLevel?
    public let timestamp: String?
    public let message: String

    public var id: Int {
        record.lineNumber
    }

    public init(record: LogRecord) {
        self.record = record
        guard let value = record.value, case .object = value else {
            level = LogEntry.level(inPlainText: record.rawText)
            timestamp = nil
            message = record.rawText
            return
        }
        level = LogEntry.levelKeys.lazy
            .compactMap { value[$0] }
            .compactMap(LogLevel.init(value:))
            .first
        timestamp = LogEntry.firstText(for: LogEntry.timestampKeys, in: value)
        message = LogEntry.firstText(for: LogEntry.messageKeys, in: value) ?? record.rawText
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

    private static func level(inPlainText text: String) -> LogLevel? {
        text.prefix(plainTextScanLength)
            .split { !$0.isLetter }
            .lazy
            .filter { $0.count >= 3 && $0.allSatisfy(\.isUppercase) }
            .compactMap { LogLevel(name: String($0)) }
            .first
    }
}
