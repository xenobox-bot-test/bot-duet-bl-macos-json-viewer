import Foundation

public struct JSONParseError: Error, Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        case unexpectedEnd
        case unexpectedCharacter(String)
        case expected(String)
        case invalidNumber
        case invalidEscape
        case unescapedControlCharacter
        case invalidUTF8
        case nestingTooDeep(limit: Int)
        case trailingContent
    }

    public let reason: Reason
    public let offset: Int
    public let line: Int
    public let column: Int

    public init(reason: Reason, offset: Int, line: Int, column: Int) {
        self.reason = reason
        self.offset = offset
        self.line = line
        self.column = column
    }
}

extension JSONParseError: LocalizedError {
    public var errorDescription: String? {
        "\(line):\(column) \(reason.message)"
    }
}

extension JSONParseError.Reason {
    public var message: String {
        switch self {
        case .unexpectedEnd:
            return "Unexpected end of input"
        case .unexpectedCharacter(let character):
            return "Unexpected character '\(character)'"
        case .expected(let token):
            return "Expected \(token)"
        case .invalidNumber:
            return "Invalid number"
        case .invalidEscape:
            return "Invalid escape sequence"
        case .unescapedControlCharacter:
            return "Unescaped control character in string"
        case .invalidUTF8:
            return "Invalid UTF-8"
        case .nestingTooDeep(let limit):
            return "Nesting exceeds \(limit) levels"
        case .trailingContent:
            return "Unexpected content after the document"
        }
    }
}
