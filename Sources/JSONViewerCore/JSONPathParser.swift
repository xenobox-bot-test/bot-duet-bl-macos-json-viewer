import Foundation

struct JSONPathParser {
    private let characters: [Character]
    private var position = 0

    init(_ source: String) {
        characters = Array(source)
    }

    mutating func parseQuery() throws -> [PathSegment] {
        skipSpaces()
        guard let first = peek() else { throw failure("Enter a path such as $.items[0]") }
        var segments: [PathSegment] = []
        if first == "$" {
            position += 1
        } else if JSONPathSyntax.isNameCharacter(first) {
            segments.append(PathSegment(isRecursive: false, selectors: [.key(try parseName())]))
        }
        segments += try parseSegments()
        skipSpaces()
        guard peek() == nil else { throw failure("Unexpected '\(String(characters[position]))'") }
        return segments
    }

    mutating func parsePredicate() throws -> FilterExpression {
        let expression = try parseAlternatives()
        guard peek() == nil else { throw failure("Unexpected '\(String(characters[position]))'") }
        return expression
    }

    private mutating func parseSegments() throws -> [PathSegment] {
        var segments: [PathSegment] = []
        while let character = peek() {
            if character == "[" {
                segments.append(PathSegment(isRecursive: false, selectors: try parseBrackets()))
            } else if consume("..") {
                let selectors = try peek() == "[" ? parseBrackets() : [parseDotSelector()]
                segments.append(PathSegment(isRecursive: true, selectors: selectors))
            } else if consume(".") {
                segments.append(PathSegment(isRecursive: false, selectors: [try parseDotSelector()]))
            } else {
                break
            }
        }
        return segments
    }

    private mutating func parseDotSelector() throws -> PathSelector {
        if consume("*") { return .wildcard }
        return .key(try parseName())
    }

    private mutating func parseName() throws -> String {
        let start = position
        while let character = peek(), JSONPathSyntax.isNameCharacter(character) {
            position += 1
        }
        guard position > start else { throw failure("Expected a key name") }
        return String(characters[start..<position])
    }

    private mutating func parseBrackets() throws -> [PathSelector] {
        position += 1
        var selectors: [PathSelector] = []
        repeat {
            skipSpaces()
            selectors.append(try parseBracketSelector())
            skipSpaces()
        } while consume(",")
        guard consume("]") else { throw failure("Expected ']'") }
        return selectors
    }

    private mutating func parseBracketSelector() throws -> PathSelector {
        guard let character = peek() else { throw failure("Expected a selector") }
        switch character {
        case "*":
            position += 1
            return .wildcard
        case "'", "\"":
            return .key(try parseQuotedText())
        case "?":
            position += 1
            return .filter(try parseAlternatives())
        default:
            return try parseIndexOrSlice()
        }
    }

    private mutating func parseIndexOrSlice() throws -> PathSelector {
        let start = try parseInteger()
        skipSpaces()
        guard consume(":") else {
            guard let start else { throw failure("Expected an index, a quoted key, '*' or '?'") }
            return .index(start)
        }
        skipSpaces()
        let end = try parseInteger()
        skipSpaces()
        var step = 1
        if consume(":") {
            skipSpaces()
            step = try parseInteger() ?? 1
        }
        guard step != 0 else { throw failure("Slice step cannot be 0") }
        return .slice(start: start, end: end, step: step)
    }

    private mutating func parseInteger() throws -> Int? {
        let start = position
        _ = consume("-")
        while let character = peek(), character.isASCII, character.isNumber {
            position += 1
        }
        guard position > start else { return nil }
        guard let value = Int(String(characters[start..<position])) else {
            position = start
            throw failure("Invalid index")
        }
        return value
    }

    private mutating func parseAlternatives() throws -> FilterExpression {
        var expression = try parseConjunction()
        skipSpaces()
        while consume("||") {
            expression = .or(expression, try parseConjunction())
            skipSpaces()
        }
        return expression
    }

    private mutating func parseConjunction() throws -> FilterExpression {
        var expression = try parseFilterTerm()
        skipSpaces()
        while consume("&&") {
            expression = .and(expression, try parseFilterTerm())
            skipSpaces()
        }
        return expression
    }

    private mutating func parseFilterTerm() throws -> FilterExpression {
        skipSpaces()
        if consume("!") {
            return .not(try parseFilterTerm())
        }
        if consume("(") {
            let expression = try parseAlternatives()
            skipSpaces()
            guard consume(")") else { throw failure("Expected ')'") }
            return expression
        }
        let left = try parseOperand()
        skipSpaces()
        for comparison in ComparisonOperator.allCases where consume(comparison.rawValue) {
            skipSpaces()
            return .comparison(left, comparison, try parseOperand())
        }
        guard case .query = left else { throw failure("Expected a comparison") }
        return .exists(left)
    }

    private mutating func parseOperand() throws -> FilterOperand {
        guard let character = peek() else { throw failure("Expected a value") }
        switch character {
        case "@", "$":
            position += 1
            return .query(startsAtRoot: character == "$", segments: try parseSegments())
        case "'", "\"":
            return .literal(.string(try parseQuotedText()))
        default:
            return .literal(try parseLiteral())
        }
    }

    private mutating func parseLiteral() throws -> JSONValue {
        let start = position
        while let character = peek(), character.isLetter || character.isNumber || "+-.".contains(character) {
            position += 1
        }
        let text = String(characters[start..<position])
        guard let value = try? JSONParser().parse(text) else {
            position = start
            throw failure("Expected a number, a quoted string, true, false or null")
        }
        return value
    }

    private mutating func parseQuotedText() throws -> String {
        let start = position
        let quote = characters[position]
        position += 1
        var text = ""
        while let character = peek() {
            position += 1
            if character == quote { return text }
            if character == "\\", let escaped = peek() {
                position += 1
                text.append(escaped)
            } else {
                text.append(character)
            }
        }
        position = start
        throw failure("Unterminated string")
    }

    private func peek() -> Character? {
        position < characters.count ? characters[position] : nil
    }

    private mutating func consume(_ token: String) -> Bool {
        guard characters[position...].starts(with: token) else { return false }
        position += token.count
        return true
    }

    private mutating func skipSpaces() {
        while let character = peek(), character.isWhitespace {
            position += 1
        }
    }

    private func failure(_ message: String.LocalizationValue) -> JSONPathError {
        JSONPathError(message: localized(message), position: position)
    }
}
