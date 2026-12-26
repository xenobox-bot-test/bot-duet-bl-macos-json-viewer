enum Byte {
    static let tab: UInt8 = 0x09
    static let lineFeed: UInt8 = 0x0A
    static let carriageReturn: UInt8 = 0x0D
    static let escape: UInt8 = 0x1B
    static let space: UInt8 = 0x20
    static let exclamation: UInt8 = 0x21
    static let quote: UInt8 = 0x22
    static let hash: UInt8 = 0x23
    static let percent: UInt8 = 0x25
    static let ampersand: UInt8 = 0x26
    static let apostrophe: UInt8 = 0x27
    static let asterisk: UInt8 = 0x2A
    static let plus: UInt8 = 0x2B
    static let comma: UInt8 = 0x2C
    static let minus: UInt8 = 0x2D
    static let period: UInt8 = 0x2E
    static let slash: UInt8 = 0x2F
    static let zero: UInt8 = 0x30
    static let nine: UInt8 = 0x39
    static let colon: UInt8 = 0x3A
    static let less: UInt8 = 0x3C
    static let equals: UInt8 = 0x3D
    static let greater: UInt8 = 0x3E
    static let question: UInt8 = 0x3F
    static let at: UInt8 = 0x40
    static let upperT: UInt8 = 0x54
    static let upperZ: UInt8 = 0x5A
    static let leftBracket: UInt8 = 0x5B
    static let backslash: UInt8 = 0x5C
    static let rightBracket: UInt8 = 0x5D
    static let underscore: UInt8 = 0x5F
    static let backtick: UInt8 = 0x60
    static let leftBrace: UInt8 = 0x7B
    static let pipe: UInt8 = 0x7C
    static let rightBrace: UInt8 = 0x7D
}

enum ProgressStep {
    static let bytes = 1_048_576
}

struct JSONReader {
    private let bytes: UnsafeBufferPointer<UInt8>
    private let maximumDepth: Int
    private let onProgress: ParseProgressHandler?
    private let allowsComments: Bool
    private(set) var commentCount = 0
    private var position = 0
    private var nextReport: Int

    init(
        bytes: UnsafeBufferPointer<UInt8>,
        maximumDepth: Int,
        onProgress: ParseProgressHandler? = nil,
        allowsComments: Bool = false
    ) {
        self.bytes = bytes
        self.maximumDepth = maximumDepth
        self.onProgress = onProgress
        self.allowsComments = allowsComments
        nextReport = onProgress == nil ? .max : ProgressStep.bytes
    }

    mutating func readDocument() throws -> JSONValue {
        if let invalid = UTF8Validator.firstInvalidOffset(in: bytes) {
            throw failure(.invalidUTF8, at: invalid)
        }
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            position = 3
        }
        skipWhitespace()
        let value = try readValue(depth: 0)
        skipWhitespace()
        guard position == bytes.count else {
            throw failure(.trailingContent, at: position)
        }
        return value
    }

    private mutating func readValue(depth: Int) throws -> JSONValue {
        guard position < bytes.count else { throw failure(.unexpectedEnd, at: position) }
        if position >= nextReport {
            nextReport = position + ProgressStep.bytes
            try onProgress?(position)
        }
        switch bytes[position] {
        case Byte.leftBrace:
            return try readObject(depth: depth + 1)
        case Byte.leftBracket:
            return try readArray(depth: depth + 1)
        case Byte.quote:
            return .string(try readString())
        case Byte.minus, Byte.zero...Byte.nine:
            return .number(try readNumber())
        case UInt8(ascii: "t"):
            try readLiteral("true")
            return .bool(true)
        case UInt8(ascii: "f"):
            try readLiteral("false")
            return .bool(false)
        case UInt8(ascii: "n"):
            try readLiteral("null")
            return .null
        default:
            throw unexpectedCharacter()
        }
    }

    private mutating func readObject(depth: Int) throws -> JSONValue {
        guard depth <= maximumDepth else {
            throw failure(.nestingTooDeep(limit: maximumDepth), at: position)
        }
        position += 1
        var members: [JSONMember] = []
        skipWhitespace()
        if consume(Byte.rightBrace) { return .object(members) }
        while true {
            guard position < bytes.count else { throw failure(.unexpectedEnd, at: position) }
            guard bytes[position] == Byte.quote else {
                throw failure(.expected("a quoted key"), at: position)
            }
            let key = try readString()
            skipWhitespace()
            try expect(Byte.colon, description: "':'")
            skipWhitespace()
            members.append(JSONMember(key: key, value: try readValue(depth: depth)))
            skipWhitespace()
            if consume(Byte.rightBrace) { return .object(members) }
            try expect(Byte.comma, description: "',' or '}'")
            skipWhitespace()
            if allowsComments, consume(Byte.rightBrace) { return .object(members) }
        }
    }

    private mutating func readArray(depth: Int) throws -> JSONValue {
        guard depth <= maximumDepth else {
            throw failure(.nestingTooDeep(limit: maximumDepth), at: position)
        }
        position += 1
        var elements: [JSONValue] = []
        skipWhitespace()
        if consume(Byte.rightBracket) { return .array(elements) }
        while true {
            elements.append(try readValue(depth: depth))
            skipWhitespace()
            if consume(Byte.rightBracket) { return .array(elements) }
            try expect(Byte.comma, description: "',' or ']'")
            skipWhitespace()
            if allowsComments, consume(Byte.rightBracket) { return .array(elements) }
        }
    }

    private mutating func readString() throws -> String {
        position += 1
        let start = position
        while position < bytes.count {
            let byte = bytes[position]
            if byte == Byte.quote {
                let text = String(decoding: slice(from: start, to: position), as: UTF8.self)
                position += 1
                return text
            }
            if byte == Byte.backslash {
                return try readEscapedString(from: start)
            }
            guard byte >= Byte.space else {
                throw failure(.unescapedControlCharacter, at: position)
            }
            position += 1
        }
        throw failure(.unexpectedEnd, at: position)
    }

    private mutating func readEscapedString(from start: Int) throws -> String {
        var output = Array(slice(from: start, to: position))
        while position < bytes.count {
            let byte = bytes[position]
            if byte == Byte.quote {
                position += 1
                return String(decoding: output, as: UTF8.self)
            }
            if byte == Byte.backslash {
                try readEscape(into: &output)
                continue
            }
            guard byte >= Byte.space else {
                throw failure(.unescapedControlCharacter, at: position)
            }
            output.append(byte)
            position += 1
        }
        throw failure(.unexpectedEnd, at: position)
    }

    private mutating func readEscape(into output: inout [UInt8]) throws {
        let escapeStart = position
        guard position + 1 < bytes.count else { throw failure(.unexpectedEnd, at: bytes.count) }
        let kind = bytes[position + 1]
        position += 2
        switch kind {
        case Byte.quote, Byte.backslash, Byte.slash:
            output.append(kind)
        case UInt8(ascii: "b"):
            output.append(0x08)
        case UInt8(ascii: "f"):
            output.append(0x0C)
        case UInt8(ascii: "n"):
            output.append(Byte.lineFeed)
        case UInt8(ascii: "r"):
            output.append(Byte.carriageReturn)
        case UInt8(ascii: "t"):
            output.append(Byte.tab)
        case UInt8(ascii: "u"):
            let scalar = try readUnicodeEscape(escapeStart: escapeStart)
            output.append(contentsOf: String(Character(scalar)).utf8)
        default:
            throw failure(.invalidEscape, at: escapeStart)
        }
    }

    private mutating func readUnicodeEscape(escapeStart: Int) throws -> Unicode.Scalar {
        let replacement: Unicode.Scalar = "\u{FFFD}"
        let first = try readHexUnit(escapeStart: escapeStart)
        guard (0xD800...0xDBFF).contains(first) else {
            return Unicode.Scalar(first) ?? replacement
        }
        guard position + 1 < bytes.count,
              bytes[position] == Byte.backslash,
              bytes[position + 1] == UInt8(ascii: "u") else {
            return replacement
        }
        let secondStart = position
        position += 2
        let second = try readHexUnit(escapeStart: secondStart)
        guard (0xDC00...0xDFFF).contains(second) else {
            position = secondStart
            return replacement
        }
        return Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)) ?? replacement
    }

    private mutating func readHexUnit(escapeStart: Int) throws -> UInt32 {
        guard position + 4 <= bytes.count else { throw failure(.invalidEscape, at: escapeStart) }
        var unit: UInt32 = 0
        for _ in 0..<4 {
            guard let digit = hexDigit(bytes[position]) else {
                throw failure(.invalidEscape, at: escapeStart)
            }
            unit = unit << 4 | digit
            position += 1
        }
        return unit
    }

    private func hexDigit(_ byte: UInt8) -> UInt32? {
        switch byte {
        case Byte.zero...Byte.nine:
            return UInt32(byte - Byte.zero)
        case UInt8(ascii: "a")...UInt8(ascii: "f"):
            return UInt32(byte - UInt8(ascii: "a")) + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"):
            return UInt32(byte - UInt8(ascii: "A")) + 10
        default:
            return nil
        }
    }

    private mutating func readNumber() throws -> JSONNumber {
        let start = position
        _ = consume(Byte.minus)
        if consume(Byte.zero) {
            if position < bytes.count, isDigit(bytes[position]) {
                throw failure(.invalidNumber, at: start)
            }
        } else if skipDigits() == 0 {
            throw failure(.invalidNumber, at: start)
        }
        if consume(Byte.period), skipDigits() == 0 {
            throw failure(.invalidNumber, at: start)
        }
        if consume(UInt8(ascii: "e")) || consume(UInt8(ascii: "E")) {
            if !consume(Byte.plus) { _ = consume(Byte.minus) }
            if skipDigits() == 0 { throw failure(.invalidNumber, at: start) }
        }
        return JSONNumber(literal: String(decoding: slice(from: start, to: position), as: UTF8.self))
    }

    private mutating func readLiteral(_ literal: StaticString) throws {
        let length = literal.utf8CodeUnitCount
        for index in 0..<length {
            guard position + index < bytes.count else {
                throw failure(.unexpectedEnd, at: bytes.count)
            }
            guard bytes[position + index] == literal.utf8Start[index] else {
                throw failure(.expected("'\(literal)'"), at: position)
            }
        }
        position += length
    }

    private mutating func skipDigits() -> Int {
        let start = position
        while position < bytes.count, isDigit(bytes[position]) {
            position += 1
        }
        return position - start
    }

    private func isDigit(_ byte: UInt8) -> Bool {
        byte >= Byte.zero && byte <= Byte.nine
    }

    private mutating func skipWhitespace() {
        while position < bytes.count {
            switch bytes[position] {
            case Byte.space, Byte.lineFeed, Byte.carriageReturn, Byte.tab:
                position += 1
            case Byte.slash:
                guard allowsComments, let end = SourceComment.end(in: bytes, from: position) else { return }
                position = end
                commentCount += 1
            default:
                return
            }
        }
    }

    private mutating func consume(_ byte: UInt8) -> Bool {
        guard position < bytes.count, bytes[position] == byte else { return false }
        position += 1
        return true
    }

    private mutating func expect(_ byte: UInt8, description: String) throws {
        guard position < bytes.count else { throw failure(.unexpectedEnd, at: position) }
        guard consume(byte) else { throw failure(.expected(description), at: position) }
    }

    private func slice(from start: Int, to end: Int) -> UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(rebasing: bytes[start..<end])
    }

    private func unexpectedCharacter() -> JSONParseError {
        let end = min(position + 4, bytes.count)
        let character = String(decoding: slice(from: position, to: end), as: UTF8.self).first
        return failure(.unexpectedCharacter(character.map(String.init) ?? ""), at: position)
    }

    private func failure(_ reason: JSONParseError.Reason, at offset: Int) -> JSONParseError {
        let location = SourceLocation(offset: offset, in: bytes)
        return JSONParseError(
            reason: reason,
            offset: offset,
            line: location.line,
            column: location.column
        )
    }
}
