import Foundation

public struct LogIdentifier: Hashable, Sendable {
    private static let limit = 5
    private static let deepest = 3
    private static let lengths = 4...200
    private static let names: Set<String> = [
        "traceid", "spanid", "requestid", "sessionid", "correlationid", "transactionid", "userid", "orderid", "jobid"
    ]
    private static let endings = ["_id", "-id", ".id"]
    private static let textLength = 4_000
    private static let named = try? NSRegularExpression(
        pattern: #"\b([A-Za-z][A-Za-z0-9_.-]*?[iI][dD])\s?[=:]\s?["']?([A-Za-z0-9][A-Za-z0-9_-]{3,199})"#
    )
    private static let unnamed = try? NSRegularExpression(
        pattern: #"\b(?:[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}|(?=[a-f]*[0-9])(?=[0-9]*[a-f])[0-9a-f]{12,64})\b"#
    )

    public let name: String?
    public let value: String

    public static func identifiers(in entry: LogEntry) -> [LogIdentifier] {
        var found: [LogIdentifier] = []
        if let value = entry.record.value { collect(from: value, depth: 0, into: &found) }
        let text = String((entry.record.value == nil ? entry.record.rawText : entry.message).prefix(textLength))
        let range = NSRange(text.startIndex..., in: text)
        for match in named?.matches(in: text, range: range) ?? [] {
            guard let name = Range(match.range(at: 1), in: text), let value = Range(match.range(at: 2), in: text),
                  isIdentifierName(String(text[name])) else { continue }
            add(LogIdentifier(name: String(text[name]), value: String(text[value])), to: &found)
        }
        for match in unnamed?.matches(in: text, range: range) ?? [] {
            guard let value = Range(match.range, in: text) else { continue }
            add(LogIdentifier(name: nil, value: String(text[value])), to: &found)
        }
        return Array(found.prefix(limit))
    }

    private static func collect(from value: JSONValue, depth: Int, into found: inout [LogIdentifier]) {
        guard case .object(let members) = value, depth < deepest else { return }
        for member in members {
            switch member.value {
            case .string(let text) where isIdentifierName(member.key) && !text.contains(where: \.isWhitespace) && !text.hasPrefix("/"):
                add(LogIdentifier(name: member.key, value: text), to: &found)
            case .number(let number) where isIdentifierName(member.key):
                add(LogIdentifier(name: member.key, value: number.literal), to: &found)
            case .object:
                collect(from: member.value, depth: depth + 1, into: &found)
            case .string, .number, .null, .bool, .array:
                break
            }
        }
    }

    private static func add(_ identifier: LogIdentifier, to found: inout [LogIdentifier]) {
        guard lengths.contains(identifier.value.utf8.count), !found.contains(where: { $0.value == identifier.value }) else { return }
        found.append(identifier)
    }

    static func isIdentifierName(_ name: String) -> Bool {
        let lowercased = name.lowercased()
        if lowercased == "id" || names.contains(lowercased) { return true }
        if endings.contains(where: { lowercased.hasSuffix($0) }) { return true }
        return (name.hasSuffix("Id") || name.hasSuffix("ID")) && name.dropLast(2).last?.isLowercase == true
    }
}
