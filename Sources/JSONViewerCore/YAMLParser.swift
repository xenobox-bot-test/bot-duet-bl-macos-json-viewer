import Foundation

public struct YAMLParser: Sendable {
    public init() {}

    public func parse(_ text: String) throws -> JSONValue {
        try parse(Data(text.utf8))
    }

    public func parse(_ data: Data, onProgress: ParseProgressHandler? = nil) throws -> JSONValue {
        try data.withUnsafeBytes { raw in
            var reader = YAMLReader(bytes: raw.bindMemory(to: UInt8.self), onProgress: onProgress)
            let documents = try reader.readDocuments()
            return documents.count > 1 ? .array(documents) : documents.first ?? .null
        }
    }
}

struct YAMLReader {
    private static let maximumDepth = 128
    private static let maximumNodes = 10_000_000
    private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
    private static let endMarker: [UInt8] = [Byte.period, Byte.period, Byte.period]
    private static let startMarker: [UInt8] = [Byte.minus, Byte.minus, Byte.minus]
    static let flowIndicators: Set<UInt8> = [
        Byte.comma, Byte.leftBracket, Byte.rightBracket, Byte.leftBrace, Byte.rightBrace
    ]
    private static let keyEnders: Set<UInt8> = flowIndicators.union([
        Byte.pipe, Byte.greater, Byte.hash, Byte.percent, Byte.at, Byte.backtick
    ])

    let bytes: UnsafeBufferPointer<UInt8>
    var position = 0
    var lineStart = 0
    var flowDepth = 0
    private let onProgress: ParseProgressHandler?
    private var nextReport: Int
    private var anchors: [String: (value: JSONValue, nodes: Int)] = [:]
    private var nodes = 0
    private var depth = 0

    init(bytes: UnsafeBufferPointer<UInt8>, onProgress: ParseProgressHandler? = nil) {
        self.bytes = bytes
        self.onProgress = onProgress
        nextReport = onProgress == nil ? .max : ProgressStep.bytes
    }

    mutating func readDocuments() throws -> [JSONValue] {
        if let invalid = UTF8Validator.firstInvalidOffset(in: bytes) { throw failure(.invalidUTF8, at: invalid) }
        if bytes.starts(with: YAMLReader.byteOrderMark) {
            position = YAMLReader.byteOrderMark.count
            lineStart = position
        }
        var documents: [JSONValue] = []
        try skipToContent()
        while true {
            while current == Byte.percent, column == 0 {
                skipLine()
                try skipToContent()
            }
            guard current != nil else { return documents }
            var startsOnMarkerLine = false
            if isAtMarker {
                position += YAMLReader.startMarker.count
                guard byte(at: position - 1) == Byte.minus else {
                    try skipToContent()
                    continue
                }
                startsOnMarkerLine = true
            }
            anchors = [:]
            documents.append(try readBlock(minimumColumn: 0, inMapping: false, startsInline: startsOnMarkerLine))
            try skipToContent()
            guard current != nil else { return documents }
            guard isAtMarker else { throw failure(.trailingContent, at: position) }
            if current == Byte.period {
                position += YAMLReader.endMarker.count
                try skipToContent()
            }
        }
    }

    var current: UInt8? {
        byte(at: position)
    }

    var column: Int {
        position - lineStart
    }

    func byte(at index: Int) -> UInt8? {
        bytes.indices.contains(index) ? bytes[index] : nil
    }

    static func isBlank(_ byte: UInt8?) -> Bool {
        byte == Byte.space || byte == Byte.tab
    }

    static func isBreak(_ byte: UInt8?) -> Bool {
        byte == nil || byte == Byte.lineFeed || byte == Byte.carriageReturn
    }

    static func isEnd(_ byte: UInt8?) -> Bool {
        isBlank(byte) || isBreak(byte)
    }

    func isFlowIndicator(at index: Int) -> Bool {
        byte(at: index).map(YAMLReader.flowIndicators.contains) == true
    }

    func isLoneIndicator(_ indicator: UInt8, at index: Int) -> Bool {
        byte(at: index) == indicator && YAMLReader.isEnd(byte(at: index + 1))
    }

    var isAtMarker: Bool {
        guard position == lineStart, position + 3 <= bytes.count, YAMLReader.isEnd(byte(at: position + 3)) else {
            return false
        }
        let start = bytes[position..<(position + 3)]
        return start.elementsEqual(YAMLReader.startMarker) || start.elementsEqual(YAMLReader.endMarker)
    }

    mutating func skipBlanks() {
        while YAMLReader.isBlank(current) { position += 1 }
    }

    mutating func skipBreak() {
        if current == Byte.carriageReturn { position += 1 }
        if current == Byte.lineFeed { position += 1 }
        lineStart = position
    }

    private mutating func skipLine() {
        while !YAMLReader.isBreak(current) { position += 1 }
    }

    private var isAtComment: Bool {
        guard current == Byte.hash else { return false }
        let previous = byte(at: position - 1)
        return YAMLReader.isEnd(previous)
            || (flowDepth > 0 && [Byte.comma, Byte.leftBracket, Byte.leftBrace].contains(previous))
    }

    mutating func skipComment() {
        if isAtComment { skipLine() }
    }

    private mutating func skipToContent() throws {
        var hasCrossedLine = false
        while true {
            skipBlanks()
            skipComment()
            guard current != nil else { return }
            guard YAMLReader.isBreak(current) else { break }
            skipBreak()
            hasCrossedLine = true
        }
        if hasCrossedLine, flowDepth == 0, let tab = bytes[lineStart..<position].firstIndex(of: Byte.tab) {
            throw failure(.tabIndentation, at: tab)
        }
    }

    private mutating func reportProgress() throws {
        guard position >= nextReport else { return }
        try onProgress?(position)
        nextReport = position + ProgressStep.bytes
    }

    private mutating func enter() throws {
        depth += 1
        guard depth <= YAMLReader.maximumDepth else {
            throw failure(.nestingTooDeep(limit: YAMLReader.maximumDepth), at: position)
        }
    }

    private mutating func readBlock(minimumColumn: Int, inMapping: Bool, startsInline: Bool) throws -> JSONValue {
        try enter()
        defer { depth -= 1 }
        nodes += 1
        let firstNode = nodes
        var anchor: String?
        var tag: String?
        var canStartCollection = !startsInline
        skipBlanks()
        while true {
            if YAMLReader.isBreak(current) || isAtComment {
                try skipToContent()
                let isListOfKey = inMapping && column == minimumColumn - 1 && isLoneIndicator(Byte.minus, at: position)
                if current == nil || isAtMarker || (column < minimumColumn && !isListOfKey) {
                    return keep(YAMLScalar.value(of: "", tag: tag), as: anchor, from: firstNode)
                }
                canStartCollection = true
            }
            if canStartCollection, startsKey() {
                return keep(try readMapping(at: column), as: anchor, from: firstNode)
            }
            if current == Byte.ampersand, anchor == nil {
                position += 1
                anchor = readWord()
            } else if current == Byte.exclamation, tag == nil {
                tag = readWord()
            } else {
                break
            }
            skipBlanks()
            canStartCollection = false
        }
        if isLoneIndicator(Byte.minus, at: position) {
            guard canStartCollection else { throw failure(.badIndentation, at: position) }
            return keep(try readSequence(at: column), as: anchor, from: firstNode)
        }
        if isLoneIndicator(Byte.question, at: position) { throw failure(.unsupportedKey, at: position) }
        if current == Byte.pipe || current == Byte.greater {
            return keep(.string(try readBlockScalar(minimumColumn: minimumColumn)), as: anchor, from: firstNode)
        }
        let value: JSONValue
        switch current {
        case Byte.asterisk:
            value = try readAlias()
        case Byte.leftBracket, Byte.leftBrace:
            value = try readFlowCollection()
        case Byte.quote, Byte.apostrophe:
            value = .string(try readQuoted())
        default:
            value = YAMLScalar.value(of: try readPlain(minimumColumn: minimumColumn), tag: tag)
        }
        skipBlanks()
        skipComment()
        guard YAMLReader.isBreak(current) else { throw unexpectedCharacter() }
        return keep(value, as: anchor, from: firstNode)
    }

    private mutating func keep(_ value: JSONValue, as anchor: String?, from firstNode: Int) -> JSONValue {
        if let anchor { anchors[anchor] = (value, nodes - firstNode + 1) }
        return value
    }

    private mutating func readWord() -> String {
        let start = position
        while !YAMLReader.isEnd(current), flowDepth == 0 || !isFlowIndicator(at: position) { position += 1 }
        return text(start..<position)
    }

    private mutating func readAlias() throws -> JSONValue {
        let start = position
        position += 1
        let name = readWord()
        guard let anchor = anchors[name] else { throw failure(.unknownAlias(name), at: start) }
        nodes += anchor.nodes
        guard nodes <= YAMLReader.maximumNodes else { throw failure(.tooManyAliases, at: start) }
        return anchor.value
    }

    func startsKey() -> Bool {
        var index = position
        while byte(at: index) == Byte.ampersand || byte(at: index) == Byte.exclamation {
            while !YAMLReader.isEnd(byte(at: index)) { index += 1 }
            while YAMLReader.isBlank(byte(at: index)) { index += 1 }
        }
        guard let first = byte(at: index), !YAMLReader.keyEnders.contains(first),
              !isLoneIndicator(Byte.minus, at: index), !isLoneIndicator(Byte.question, at: index) else { return false }
        if first == Byte.quote || first == Byte.apostrophe {
            guard var end = endOfQuotedKey(from: index) else { return false }
            while YAMLReader.isBlank(byte(at: end)) { end += 1 }
            return isLoneIndicator(Byte.colon, at: end)
        }
        while !YAMLReader.isBreak(byte(at: index)) {
            if isLoneIndicator(Byte.colon, at: index) { return true }
            if byte(at: index) == Byte.hash, YAMLReader.isBlank(byte(at: index - 1)) { return false }
            index += 1
        }
        return false
    }

    private func endOfQuotedKey(from start: Int) -> Int? {
        let quote = byte(at: start)
        var index = start + 1
        while !YAMLReader.isBreak(byte(at: index)) {
            if byte(at: index) == Byte.backslash, quote == Byte.quote {
                index += 2
            } else if byte(at: index) != quote {
                index += 1
            } else if quote == Byte.apostrophe, byte(at: index + 1) == quote {
                index += 2
            } else {
                return index + 1
            }
        }
        return nil
    }

    private mutating func readKey() throws -> String {
        let anchor = try readKeyProperties()
        let key: String
        switch current {
        case Byte.quote, Byte.apostrophe:
            key = try readQuoted()
        case Byte.asterisk:
            key = try readAliasKey()
        default:
            let start = position
            while !isLoneIndicator(Byte.colon, at: position) { position += 1 }
            var end = position
            while end > start, YAMLReader.isBlank(byte(at: end - 1)) { end -= 1 }
            key = text(start..<end)
        }
        if let anchor { anchors[anchor] = (.string(key), 1) }
        return key
    }

    private mutating func readKeyProperties() throws -> String? {
        var anchor: String?
        while current == Byte.ampersand || current == Byte.exclamation {
            if current == Byte.ampersand {
                position += 1
                anchor = readWord()
            } else {
                _ = readWord()
            }
            if flowDepth > 0 { try skipInsideFlow() } else { skipBlanks() }
        }
        return anchor
    }

    private mutating func readAliasKey() throws -> String {
        let start = position
        guard let key = try readAlias().scalarText else { throw failure(.unsupportedKey, at: start) }
        return key
    }

    private mutating func readMapping(at start: Int) throws -> JSONValue {
        var members: [JSONMember] = []
        while true {
            guard startsKey() else {
                throw failure(isLoneIndicator(Byte.question, at: position) ? .unsupportedKey : .expected("':'"), at: position)
            }
            let key = try readKey()
            skipBlanks()
            position += 1
            let value = try readBlock(minimumColumn: start + 1, inMapping: true, startsInline: true)
            members.append(JSONMember(key: key, value: value))
            try reportProgress()
            try skipToContent()
            if current == nil || isAtMarker || column < start { return .object(YAMLReader.merged(members)) }
            guard column == start else { throw failure(.badIndentation, at: position) }
        }
    }

    private mutating func readSequence(at start: Int) throws -> JSONValue {
        var elements: [JSONValue] = []
        while true {
            position += 1
            elements.append(try readBlock(minimumColumn: start + 1, inMapping: false, startsInline: false))
            try reportProgress()
            try skipToContent()
            if current == nil || isAtMarker || column < start { return .array(elements) }
            guard column == start else { throw failure(.badIndentation, at: position) }
            guard isLoneIndicator(Byte.minus, at: position) else { return .array(elements) }
        }
    }

    private static func merged(_ members: [JSONMember]) -> [JSONMember] {
        guard members.contains(where: { $0.key == YAMLScalar.mergeKey }) else { return members }
        var known = Set(members.map(\.key))
        return members.flatMap { member -> [JSONMember] in
            guard member.key == YAMLScalar.mergeKey else { return [member] }
            let sources: [JSONValue]
            switch member.value {
            case .object:
                sources = [member.value]
            case .array(let elements):
                sources = elements
            default:
                return [member]
            }
            return sources.flatMap { source -> [JSONMember] in
                guard case .object(let added) = source else { return [] }
                return added.filter { known.insert($0.key).inserted }
            }
        }
    }

    private mutating func readFlowCollection() throws -> JSONValue {
        flowDepth += 1
        defer { flowDepth -= 1 }
        return try current == Byte.leftBracket ? readFlowSequence() : readFlowMapping()
    }

    private mutating func skipInsideFlow() throws {
        try skipToContent()
        if current == nil { throw failure(.unexpectedEnd, at: position) }
        if isAtMarker { throw unexpectedCharacter() }
    }

    private var isAtFlowColon: Bool {
        current == Byte.colon && (YAMLReader.isEnd(byte(at: position + 1)) || isFlowIndicator(at: position + 1))
    }

    private mutating func readFlowNode() throws -> JSONValue {
        try enter()
        defer { depth -= 1 }
        nodes += 1
        let firstNode = nodes
        var anchor: String?
        var tag: String?
        while current == Byte.ampersand || current == Byte.exclamation {
            if current == Byte.ampersand {
                position += 1
                anchor = readWord()
            } else {
                tag = readWord()
            }
            try skipInsideFlow()
        }
        let value: JSONValue
        switch current {
        case Byte.leftBracket:
            value = try readFlowSequence()
        case Byte.leftBrace:
            value = try readFlowMapping()
        case Byte.quote, Byte.apostrophe:
            value = .string(try readQuoted())
        case Byte.asterisk:
            value = try readAlias()
        case Byte.comma, Byte.rightBracket, Byte.rightBrace:
            value = YAMLScalar.value(of: "", tag: tag)
        default:
            value = YAMLScalar.value(of: try readFlowPlain(), tag: tag)
        }
        return keep(value, as: anchor, from: firstNode)
    }

    private mutating func readFlowKey() throws -> String {
        let anchor = try readKeyProperties()
        let key: String
        switch current {
        case Byte.quote, Byte.apostrophe:
            key = try readQuoted()
        case Byte.asterisk:
            key = try readAliasKey()
        case Byte.leftBracket, Byte.leftBrace:
            throw failure(.unsupportedKey, at: position)
        default:
            key = try readFlowPlain()
        }
        if let anchor { anchors[anchor] = (.string(key), 1) }
        return key
    }

    private mutating func readFlowPlain() throws -> String {
        if isAtFlowColon { return "" }
        return try readPlain(minimumColumn: 0)
    }

    private mutating func readFlowMapping() throws -> JSONValue {
        position += 1
        var members: [JSONMember] = []
        while true {
            try skipInsideFlow()
            if current == Byte.rightBrace {
                position += 1
                return .object(YAMLReader.merged(members))
            }
            let isQuoted = current == Byte.quote || current == Byte.apostrophe
            let key = try readFlowKey()
            try skipInsideFlow()
            var value = JSONValue.null
            if isAtFlowColon || (isQuoted && current == Byte.colon) {
                position += 1
                try skipInsideFlow()
                value = try readFlowNode()
                try skipInsideFlow()
            }
            members.append(JSONMember(key: key, value: value))
            if current == Byte.comma {
                position += 1
            } else if current != Byte.rightBrace {
                throw failure(.expected("',' or '}'"), at: position)
            }
        }
    }

    private mutating func readFlowSequence() throws -> JSONValue {
        position += 1
        var elements: [JSONValue] = []
        while true {
            try skipInsideFlow()
            if current == Byte.rightBracket {
                position += 1
                return .array(elements)
            }
            let start = (position, lineStart)
            let isQuoted = current == Byte.quote || current == Byte.apostrophe
            var element = try readFlowNode()
            try skipInsideFlow()
            if isAtFlowColon || (isQuoted && current == Byte.colon) {
                (position, lineStart) = start
                let key = try readFlowKey()
                try skipInsideFlow()
                position += 1
                try skipInsideFlow()
                let value = try readFlowNode()
                element = .object([JSONMember(key: key, value: value)])
                try skipInsideFlow()
            }
            elements.append(element)
            if current == Byte.comma {
                position += 1
            } else if current != Byte.rightBracket {
                throw failure(.expected("',' or ']'"), at: position)
            }
        }
    }

    func text(_ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
    }

    func unexpectedCharacter() -> JSONParseError {
        guard position < bytes.count else { return failure(.unexpectedEnd, at: position) }
        let rest = String(decoding: UnsafeBufferPointer(rebasing: bytes[position..<min(position + 32, bytes.count)]), as: UTF8.self)
        return failure(.unexpectedCharacter(String(rest.prefix(1))), at: position)
    }

    func failure(_ reason: JSONParseError.Reason, at offset: Int) -> JSONParseError {
        let location = SourceLocation(offset: offset, in: bytes)
        return JSONParseError(reason: reason, offset: offset, line: location.line, column: location.column)
    }
}
