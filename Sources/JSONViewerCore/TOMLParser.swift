import Foundation

public struct TOMLParser: Sendable {
    public init() {}

    public func parse(_ text: String) throws -> JSONValue {
        try parse(Data(text.utf8))
    }

    public func parse(_ data: Data, onProgress: ParseProgressHandler? = nil) throws -> JSONValue {
        try data.withUnsafeBytes { raw in
            var reader = TOMLReader(bytes: raw.bindMemory(to: UInt8.self), onProgress: onProgress)
            return try reader.readDocument()
        }
    }
}

private final class TOMLTable {
    enum Origin {
        case implied
        case header
        case dotted
    }

    final class List {
        var tables: [TOMLTable]

        init(_ table: TOMLTable) {
            tables = [table]
        }
    }

    enum Node {
        case value(JSONValue)
        case table(TOMLTable)
        case list(List)
    }

    var origin: Origin
    private var keys: [String] = []
    private var nodes: [String: Node] = [:]

    init(_ origin: Origin) {
        self.origin = origin
    }

    func node(_ key: String) -> Node? {
        nodes[key]
    }

    func add(_ node: Node, key: String) {
        keys.append(key)
        nodes[key] = node
    }

    var value: JSONValue {
        .object(keys.compactMap { key in
            switch nodes[key] {
            case .value(let value)?:
                return JSONMember(key: key, value: value)
            case .table(let table)?:
                return JSONMember(key: key, value: table.value)
            case .list(let list)?:
                return JSONMember(key: key, value: .array(list.tables.map(\.value)))
            case nil:
                return nil
            }
        })
    }
}

private struct TOMLReader {
    private static let maximumDepth = 128
    private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
    private static let decimal =
        #/[+\-]?(?:0|[1-9](?:_?[0-9])*)(?:\.[0-9](?:_?[0-9])*)?(?:[eE][+\-]?[0-9](?:_?[0-9])*)?/#
    private static let radixes: [(prefix: String, radix: Int)] = [("0x", 16), ("0o", 8), ("0b", 2)]
    private static let date =
        #/[0-9]{4}-[0-9]{2}-[0-9]{2}(?:[Tt ][0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:\.[0-9]+)?)?(?:[Zz]|[+\-][0-9]{2}:[0-9]{2})?)?/#
    private static let clock = #/[0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:\.[0-9]+)?)?/#
    private static let words: [String: JSONValue] = [
        "true": .bool(true), "false": .bool(false),
        "inf": .string("inf"), "+inf": .string("+inf"), "-inf": .string("-inf"),
        "nan": .string("nan"), "+nan": .string("+nan"), "-nan": .string("-nan")
    ]
    private static let escapes: [UInt8: UInt8] = [
        UInt8(ascii: "b"): 8, UInt8(ascii: "t"): 9, UInt8(ascii: "n"): 10, UInt8(ascii: "f"): 12,
        UInt8(ascii: "r"): 13, UInt8(ascii: "e"): 27, Byte.quote: Byte.quote, Byte.backslash: Byte.backslash
    ]
    private static let escapeLengths: [UInt8: Int] = [UInt8(ascii: "x"): 2, UInt8(ascii: "u"): 4, UInt8(ascii: "U"): 8]
    private static let dateLength = 10

    private let bytes: UnsafeBufferPointer<UInt8>
    private let onProgress: ParseProgressHandler?
    private var position = 0
    private var nextReport: Int

    init(bytes: UnsafeBufferPointer<UInt8>, onProgress: ParseProgressHandler?) {
        self.bytes = bytes
        self.onProgress = onProgress
        nextReport = onProgress == nil ? .max : ProgressStep.bytes
    }

    mutating func readDocument() throws -> JSONValue {
        if let invalid = UTF8Validator.firstInvalidOffset(in: bytes) { throw failure(.invalidUTF8, at: invalid) }
        if bytes.starts(with: TOMLReader.byteOrderMark) { position = TOMLReader.byteOrderMark.count }
        let root = TOMLTable(.header)
        var table = root
        skipToContent()
        while let byte = current {
            if byte == Byte.leftBracket {
                table = try readHeader(in: root)
            } else {
                try readPair(into: table, depth: 1)
            }
            try endLine()
            skipToContent()
            if position >= nextReport {
                nextReport = position + ProgressStep.bytes
                try onProgress?(position)
            }
        }
        return root.value
    }

    private var current: UInt8? {
        byte(at: position)
    }

    private func byte(at index: Int) -> UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private static func isBlank(_ byte: UInt8?) -> Bool {
        byte == Byte.space || byte == Byte.tab
    }

    private static func isBreak(_ byte: UInt8?) -> Bool {
        byte == nil || byte == Byte.lineFeed || byte == Byte.carriageReturn
    }

    private static func isDigit(_ byte: UInt8?) -> Bool {
        guard let byte else { return false }
        return byte >= Byte.zero && byte <= Byte.nine
    }

    private mutating func skipBlanks() {
        while TOMLReader.isBlank(current) { position += 1 }
    }

    private mutating func skipToContent() {
        while let byte = current {
            if byte == Byte.hash {
                while !TOMLReader.isBreak(current) { position += 1 }
            } else if TOMLReader.isBlank(byte) || TOMLReader.isBreak(byte) {
                position += 1
            } else {
                return
            }
        }
    }

    private func endLine() throws {
        var reader = self
        reader.skipBlanks()
        guard TOMLReader.isBreak(reader.current) || reader.current == Byte.hash else { throw reader.unexpectedCharacter() }
    }

    private mutating func readHeader(in root: TOMLTable) throws -> TOMLTable {
        let start = position
        position += 1
        let isList = current == Byte.leftBracket
        if isList { position += 1 }
        skipBlanks()
        let path = try readKeys()
        for _ in 0..<(isList ? 2 : 1) {
            guard current == Byte.rightBracket else { throw unexpectedCharacter() }
            position += 1
        }
        var parent = root
        for key in path.dropLast() {
            switch parent.node(key) {
            case nil:
                let table = TOMLTable(.implied)
                parent.add(.table(table), key: key)
                parent = table
            case .table(let table)?:
                parent = table
            case .list(let list)?:
                parent = list.tables[list.tables.count - 1]
            case .value?:
                throw failure(.repeatedKey(key), at: start)
            }
        }
        let key = path[path.count - 1]
        switch parent.node(key) {
        case nil:
            let table = TOMLTable(.header)
            parent.add(isList ? .list(TOMLTable.List(table)) : .table(table), key: key)
            return table
        case .list(let list)? where isList:
            let table = TOMLTable(.header)
            list.tables.append(table)
            return table
        case .table(let table)? where !isList && table.origin == .implied:
            table.origin = .header
            return table
        default:
            throw failure(.repeatedKey(key), at: start)
        }
    }

    private mutating func readPair(into table: TOMLTable, depth: Int) throws {
        let start = position
        let path = try readKeys()
        guard current == Byte.equals else { throw unexpectedCharacter() }
        position += 1
        skipBlanks()
        let value = try readValue(depth: depth)
        var parent = table
        for key in path.dropLast() {
            switch parent.node(key) {
            case nil:
                let table = TOMLTable(.dotted)
                parent.add(.table(table), key: key)
                parent = table
            case .table(let table)? where table.origin == .dotted:
                parent = table
            default:
                throw failure(.repeatedKey(key), at: start)
            }
        }
        let key = path[path.count - 1]
        guard parent.node(key) == nil else { throw failure(.repeatedKey(key), at: start) }
        parent.add(.value(value), key: key)
    }

    private mutating func readKeys() throws -> [String] {
        var keys: [String] = []
        while true {
            guard keys.count < TOMLReader.maximumDepth else { throw tooDeep() }
            keys.append(try readKey())
            skipBlanks()
            guard current == Byte.period else { return keys }
            position += 1
            skipBlanks()
        }
    }

    private mutating func readKey() throws -> String {
        if current == Byte.quote || current == Byte.apostrophe { return try readLineString() }
        let start = position
        while let byte = current, TOMLReader.isBareKeyByte(byte) { position += 1 }
        guard position > start else { throw unexpectedCharacter() }
        return text(from: start, to: position)
    }

    private static func isBareKeyByte(_ byte: UInt8) -> Bool {
        let letter = byte | 0x20
        return (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(letter) || isDigit(byte)
            || byte == Byte.minus || byte == Byte.underscore
    }

    private mutating func readValue(depth: Int) throws -> JSONValue {
        guard depth < TOMLReader.maximumDepth else { throw tooDeep() }
        switch current {
        case Byte.quote?, Byte.apostrophe?:
            let isLong = byte(at: position + 1) == current && byte(at: position + 2) == current
            let text = try isLong ? readLongString() : readLineString()
            return .string(text)
        case Byte.leftBracket?:
            return try readList(depth: depth)
        case Byte.leftBrace?:
            return try readInlineTable(depth: depth)
        default:
            return try readScalar()
        }
    }

    private mutating func readList(depth: Int) throws -> JSONValue {
        var elements: [JSONValue] = []
        position += 1
        while true {
            skipToContent()
            if current == Byte.rightBracket { break }
            elements.append(try readValue(depth: depth + 1))
            skipToContent()
            if current == Byte.rightBracket { break }
            guard current == Byte.comma else { throw unexpectedCharacter() }
            position += 1
        }
        position += 1
        return .array(elements)
    }

    private mutating func readInlineTable(depth: Int) throws -> JSONValue {
        let table = TOMLTable(.header)
        position += 1
        while true {
            skipToContent()
            if current == Byte.rightBrace { break }
            try readPair(into: table, depth: depth + 1)
            skipToContent()
            if current == Byte.rightBrace { break }
            guard current == Byte.comma else { throw unexpectedCharacter() }
            position += 1
        }
        position += 1
        return table.value
    }

    private mutating func readScalar() throws -> JSONValue {
        let start = position
        skipScalar()
        let firstEnd = position
        if firstEnd - start == TOMLReader.dateLength, current == Byte.space,
           TOMLReader.isDigit(byte(at: position + 1)) {
            position += 1
            skipScalar()
        }
        for end in [position, firstEnd] {
            position = end
            let source = text(from: start, to: end)
            if let word = TOMLReader.words[source] { return word }
            if source.wholeMatch(of: TOMLReader.date) != nil || source.wholeMatch(of: TOMLReader.clock) != nil {
                return .string(source)
            }
            if let number = TOMLReader.number(source) { return .number(JSONNumber(literal: number)) }
        }
        position = start
        guard TOMLReader.isDigit(current) || current == Byte.plus || current == Byte.minus else { throw unexpectedCharacter() }
        throw failure(.invalidNumber, at: start)
    }

    private mutating func skipScalar() {
        while let byte = current, !TOMLReader.isBlank(byte), !TOMLReader.isBreak(byte), byte != Byte.comma,
              byte != Byte.rightBracket, byte != Byte.rightBrace, byte != Byte.hash {
            position += 1
        }
    }

    private static func number(_ source: String) -> String? {
        if source.wholeMatch(of: decimal) != nil {
            return source.filter { $0 != "_" }.replacing(#/^\+/#, with: "")
        }
        guard let (prefix, radix) = radixes.first(where: { source.hasPrefix($0.prefix) }) else { return nil }
        let digits = source.dropFirst(prefix.count)
        guard !digits.hasPrefix("_"), !digits.hasPrefix("+"), !digits.hasSuffix("_"), !digits.contains("__") else { return nil }
        return UInt64(digits.filter { $0 != "_" }, radix: radix).map(String.init)
    }

    private mutating func readLineString() throws -> String {
        let quote = current
        var output: [UInt8] = []
        position += 1
        while let byte = current {
            if byte == quote {
                position += 1
                return String(decoding: output, as: UTF8.self)
            }
            if TOMLReader.isBreak(byte) { throw failure(.unescapedControlCharacter, at: position) }
            try readCharacter(into: &output, isLiteral: quote == Byte.apostrophe)
        }
        throw failure(.unexpectedEnd, at: position)
    }

    private mutating func readLongString() throws -> String {
        let quote = current
        var output: [UInt8] = []
        position += 3
        if current == Byte.carriageReturn, byte(at: position + 1) == Byte.lineFeed { position += 1 }
        if current == Byte.lineFeed { position += 1 }
        while let byte = current {
            guard byte == quote else {
                if quote == Byte.quote, byte == Byte.backslash, skipEscapedBreak() { continue }
                try readCharacter(into: &output, isLiteral: quote == Byte.apostrophe)
                continue
            }
            var end = position
            while self.byte(at: end) == quote, end - position < 5 { end += 1 }
            let count = end - position
            position = end
            output += Array(repeating: byte, count: count < 3 ? count : count - 3)
            if count >= 3 { return String(decoding: output, as: UTF8.self) }
        }
        throw failure(.unexpectedEnd, at: position)
    }

    private mutating func skipEscapedBreak() -> Bool {
        var end = position + 1
        while TOMLReader.isBlank(byte(at: end)) { end += 1 }
        guard end < bytes.count, TOMLReader.isBreak(bytes[end]) else { return false }
        while end < bytes.count, TOMLReader.isBlank(bytes[end]) || TOMLReader.isBreak(bytes[end]) { end += 1 }
        position = end
        return true
    }

    private mutating func readCharacter(into output: inout [UInt8], isLiteral: Bool) throws {
        let start = position
        let byte = bytes[start]
        position += 1
        guard !isLiteral, byte == Byte.backslash else {
            output.append(byte)
            return
        }
        guard let escape = current else { throw failure(.unexpectedEnd, at: position) }
        position += 1
        if let character = TOMLReader.escapes[escape] {
            output.append(character)
            return
        }
        guard let length = TOMLReader.escapeLengths[escape], position + length <= bytes.count,
              let code = UInt32(text(from: position, to: position + length), radix: 16),
              let scalar = Unicode.Scalar(code) else { throw failure(.invalidEscape, at: start) }
        position += length
        output += Array(String(Character(scalar)).utf8)
    }

    private func text(from start: Int, to end: Int) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)
    }

    private func tooDeep() -> JSONParseError {
        failure(.nestingTooDeep(limit: TOMLReader.maximumDepth), at: position)
    }

    private func unexpectedCharacter() -> JSONParseError {
        guard position < bytes.count else { return failure(.unexpectedEnd, at: position) }
        let rest = text(from: position, to: min(position + 32, bytes.count))
        return failure(.unexpectedCharacter(String(rest.prefix(1))), at: position)
    }

    private func failure(_ reason: JSONParseError.Reason, at offset: Int) -> JSONParseError {
        let location = SourceLocation(offset: offset, in: bytes)
        return JSONParseError(reason: reason, offset: offset, line: location.line, column: location.column)
    }
}
