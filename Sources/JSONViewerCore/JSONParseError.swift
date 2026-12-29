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
        case badIndentation
        case tabIndentation
        case unknownAlias(String)
        case tooManyAliases
        case unsupportedKey
        case repeatedKey(String)
        case invalidPropertyList
        case invalidXML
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
            return localized("Unexpected end of input")
        case .unexpectedCharacter(let character):
            return localized("Unexpected character '\(character)'")
        case .expected(let token):
            return localized("Expected \(localized(String.LocalizationValue(token)))")
        case .invalidNumber:
            return localized("Invalid number")
        case .invalidEscape:
            return localized("Invalid escape sequence")
        case .unescapedControlCharacter:
            return localized("Unescaped control character in string")
        case .invalidUTF8:
            return localized("Invalid UTF-8")
        case .nestingTooDeep(let limit):
            return localized("Nesting exceeds \(limit) levels")
        case .trailingContent:
            return localized("Unexpected content after the document")
        case .badIndentation:
            return localized("The indentation does not fit the lines above")
        case .tabIndentation:
            return localized("YAML cannot be indented with tabs")
        case .unknownAlias(let name):
            return localized("No anchor is named \(name)")
        case .tooManyAliases:
            return localized("The aliases repeat too many values")
        case .unsupportedKey:
            return localized("This kind of key cannot be shown")
        case .repeatedKey(let key):
            return localized("The key \(key) is set twice")
        case .invalidPropertyList:
            return localized("This is not a valid property list")
        case .invalidXML:
            return localized("This is not valid XML")
        }
    }
}
