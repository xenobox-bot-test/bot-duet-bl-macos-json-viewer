public struct ColorText: Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let opacity: Double

    public init?(_ value: JSONValue) {
        guard case .string(let text) = value, text.hasPrefix("#"), text.utf8.count <= 9 else { return nil }
        let digits = text.dropFirst().compactMap(\.hexDigitValue)
        guard digits.count == text.count - 1 else { return nil }
        let parts: [Double]
        switch digits.count {
        case 3, 4:
            guard digits.contains(where: { $0 > 9 }) else { return nil }
            parts = digits.map { Double($0) / 15 }
        case 6, 8:
            parts = stride(from: 0, to: digits.count, by: 2).map { Double(digits[$0] * 16 + digits[$0 + 1]) / 255 }
        default:
            return nil
        }
        red = parts[0]
        green = parts[1]
        blue = parts[2]
        opacity = parts.count == 4 ? parts[3] : 1
    }
}
