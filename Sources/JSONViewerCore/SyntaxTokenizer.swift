public struct SyntaxToken: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case key
        case string
        case number
        case literal
        case punctuation
        case comment
    }

    public let kind: Kind
    public let range: Range<Int>

    public init(kind: Kind, range: Range<Int>) {
        self.kind = kind
        self.range = range
    }
}

public enum SyntaxTokenizer {
    private static let literals: Set<String> = ["true", "false", "null"]

    public static func tokens(in text: String, allowsComments: Bool = false) -> [SyntaxToken] {
        let units = Array(text.utf16)
        var tokens: [SyntaxToken] = []
        var index = 0
        while index < units.count {
            let start = index
            let unit = units[index]
            if allowsComments, let end = SourceComment.end(in: units, from: index) {
                index = end
                tokens.append(SyntaxToken(kind: .comment, range: start..<index))
            } else if unit == quote {
                index = endOfString(in: units, from: index)
                let kind: SyntaxToken.Kind = isFollowedByColon(units, at: index) ? .key : .string
                tokens.append(SyntaxToken(kind: kind, range: start..<index))
            } else if isPunctuation(unit) {
                index += 1
                tokens.append(SyntaxToken(kind: .punctuation, range: start..<index))
            } else if isDigit(unit) || unit == minus {
                index += 1
                while index < units.count, isNumberPart(units[index]) {
                    index += 1
                }
                tokens.append(SyntaxToken(kind: .number, range: start..<index))
            } else if isWordPart(unit) {
                while index < units.count, isWordPart(units[index]) {
                    index += 1
                }
                if literals.contains(String(decoding: units[start..<index], as: UTF16.self)) {
                    tokens.append(SyntaxToken(kind: .literal, range: start..<index))
                }
            } else {
                index += 1
            }
        }
        return tokens
    }

    private static let quote = UInt16(Byte.quote)
    private static let minus = UInt16(Byte.minus)

    private static func endOfString(in units: [UInt16], from start: Int) -> Int {
        var index = start + 1
        while index < units.count {
            switch units[index] {
            case UInt16(Byte.backslash):
                index += 2
            case quote:
                return index + 1
            case UInt16(Byte.lineFeed):
                return index
            default:
                index += 1
            }
        }
        return units.count
    }

    private static func isFollowedByColon(_ units: [UInt16], at start: Int) -> Bool {
        var index = start
        while index < units.count, units[index] == UInt16(Byte.space) || units[index] == UInt16(Byte.tab) {
            index += 1
        }
        return index < units.count && units[index] == UInt16(Byte.colon)
    }

    private static func isPunctuation(_ unit: UInt16) -> Bool {
        switch UInt8(truncatingIfNeeded: unit) {
        case Byte.leftBrace, Byte.rightBrace, Byte.leftBracket, Byte.rightBracket, Byte.colon, Byte.comma:
            return unit < 0x80
        default:
            return false
        }
    }

    private static func isDigit(_ unit: UInt16) -> Bool {
        unit >= UInt16(Byte.zero) && unit <= UInt16(Byte.nine)
    }

    private static func isNumberPart(_ unit: UInt16) -> Bool {
        isDigit(unit) || unit == UInt16(Byte.period) || unit == UInt16(Byte.plus) || unit == minus
            || unit == UInt16(UInt8(ascii: "e")) || unit == UInt16(UInt8(ascii: "E"))
    }

    private static func isWordPart(_ unit: UInt16) -> Bool {
        let lowercased = unit | 0x20
        return isDigit(unit) || unit == UInt16(UInt8(ascii: "_"))
            || (lowercased >= UInt16(UInt8(ascii: "a")) && lowercased <= UInt16(UInt8(ascii: "z")))
    }
}
