import Foundation

public enum UnixTime {
    private static let names: Set<String> = [
        "ts", "time", "date", "timestamp", "epoch", "exp", "iat", "nbf",
        "created", "updated", "modified", "deleted", "expires", "expiry", "started", "ended", "finished"
    ]
    private static let endings = ["At", "Time", "Date", "Timestamp", "Ts", "_at", "_time", "_date", "_timestamp", "_ts", "_on"]
    private static let units = ["Millis", "_millis", "Ms", "_ms", "Seconds", "_seconds", "Sec", "_sec"]

    public static func text(of literal: String, forKey key: String, timeZone: TimeZone = .current) -> String? {
        guard literal.utf8.count >= 10, isTimeKey(key),
              let decoded = DecodedValue(.number(JSONNumber(literal: literal)), timeZone: timeZone) else { return nil }
        return decoded.text.split(separator: "\n").first.map(String.init)
    }

    static func isTimeKey(_ key: String) -> Bool {
        let unit = units.first { key.count > $0.count && key.hasSuffix($0) }
        let name = String(key.dropLast(unit?.count ?? 0))
        return names.contains(name.lowercased()) || endings.contains { name.count > $0.count && name.hasSuffix($0) }
    }
}
