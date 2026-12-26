import Foundation

public struct DecodedValue: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case time = "Unix time"
        case token = "JSON Web Token"
        case json = "JSON in text"
        case base64 = "Base64"
        case percentEncoding = "URL encoding"
    }

    private static let maximumLength = 200_000
    private static let shortestBase64 = 16
    private static let readableYears = 2001..<2100

    public let kind: Kind
    public let text: String

    public var isJSON: Bool {
        kind == .json || kind == .token
    }

    private init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }

    public init?(_ value: JSONValue, timeZone: TimeZone = .current) {
        switch value {
        case .number(let number):
            self.init(time: number.literal, timeZone: timeZone)
        case .string(let text):
            guard text.utf8.count <= DecodedValue.maximumLength else { return nil }
            let decoded = DecodedValue(time: text, timeZone: timeZone) ?? DecodedValue(token: text)
                ?? DecodedValue(json: text) ?? DecodedValue(percentEncoded: text) ?? DecodedValue(base64: text)
            guard let decoded else { return nil }
            self = decoded
        case .null, .bool, .array, .object:
            return nil
        }
    }

    private init?(time literal: String, timeZone: TimeZone) {
        let unitsPerSecond: [Int: Double] = [10: 1, 13: 1_000, 16: 1_000_000, 19: 1_000_000_000]
        let digits = literal.prefix { $0 != "." }
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let units = unitsPerSecond[digits.count],
              let number = Double(literal) else { return nil }
        let date = Date(timeIntervalSince1970: number / units)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard DecodedValue.readableYears.contains(calendar.component(.year, from: date)) else { return nil }
        let hasFraction = digits.count > 10 || digits.count < literal.count
        let local = DecodedValue.text(of: date, in: timeZone, hasFraction: hasFraction)
        guard let utc = TimeZone(identifier: "UTC"), timeZone.secondsFromGMT(for: date) != 0 else {
            self.init(.time, "\(local) UTC")
            return
        }
        let offset = timeZone.secondsFromGMT(for: date) / 60
        let zone = String(format: "%@%02d:%02d", offset < 0 ? "-" : "+", abs(offset) / 60, abs(offset) % 60)
        self.init(.time, "\(local) UTC\(zone)\n\(DecodedValue.text(of: date, in: utc, hasFraction: hasFraction)) UTC")
    }

    private static func text(of date: Date, in timeZone: TimeZone, hasFraction: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = hasFraction ? "yyyy-MM-dd HH:mm:ss.SSS" : "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private init?(token text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let header = DecodedValue.object(inBase64: parts[0]), header["alg"] != nil,
              let payload = DecodedValue.object(inBase64: parts[1]) else { return nil }
        let content = JSONValue.object([
            JSONMember(key: "header", value: header), JSONMember(key: "payload", value: payload)
        ])
        self.init(.token, JSONFormatter().string(from: content))
    }

    private static func object(inBase64 text: Substring) -> JSONValue? {
        guard let data = data(inBase64: text), let value = try? JSONParser().parse(data), value.isObject else {
            return nil
        }
        return value
    }

    private static func data(inBase64 text: Substring) -> Data? {
        var standard = text.replacing("-", with: "+").replacing("_", with: "/")
        while standard.count % 4 != 0 { standard += "=" }
        return Data(base64Encoded: String(standard))
    }

    private init?(json text: String) {
        guard let first = text.first(where: { !$0.isWhitespace }), first == "{" || first == "[",
              let value = try? JSONParser().parse(text), value.childCount > 0 else { return nil }
        self.init(.json, JSONFormatter().string(from: value))
    }

    private init?(percentEncoded text: String) {
        guard text.contains("%"), let decoded = text.removingPercentEncoding, decoded != text else { return nil }
        self.init(.percentEncoding, decoded)
    }

    private init?(base64 text: String) {
        guard text.count >= DecodedValue.shortestBase64, text.count % 4 == 0 || text.contains(where: { "-_".contains($0) }),
              text.contains(where: \.isUppercase), text.contains(where: \.isLowercase),
              let data = DecodedValue.data(inBase64: text[...]), let decoded = String(data: data, encoding: .utf8),
              !decoded.isEmpty, decoded.unicodeScalars.allSatisfy(DecodedValue.isReadable) else { return nil }
        self.init(.base64, decoded)
    }

    private static func isReadable(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control:
            return scalar == "\n" || scalar == "\r" || scalar == "\t"
        case .unassigned, .privateUse, .surrogate:
            return false
        default:
            return true
        }
    }
}
