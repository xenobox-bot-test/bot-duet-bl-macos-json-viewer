enum YAMLScalar {
    static let mergeKey = "<<"

    private static let textTags: Set<String> = ["!!str", "!", "!<tag:yaml.org,2002:str>"]
    private static let nulls: Set<String> = ["", "~", "null", "Null", "NULL"]
    private static let trues: Set<String> = ["true", "True", "TRUE"]
    private static let falses: Set<String> = ["false", "False", "FALSE"]

    static func value(of text: String, tag: String?) -> JSONValue {
        if let tag, textTags.contains(tag) { return .string(text) }
        if nulls.contains(text) { return .null }
        if trues.contains(text) { return .bool(true) }
        if falses.contains(text) { return .bool(false) }
        return numberLiteral(text).map { .number(JSONNumber(literal: $0)) } ?? .string(text)
    }

    private static func numberLiteral(_ text: String) -> String? {
        guard let first = text.utf8.first,
              first == Byte.plus || first == Byte.minus || first == Byte.period || isDigit(first) else { return nil }
        let isNegative = first == Byte.minus
        let digits = isNegative || first == Byte.plus ? String(text.dropFirst()) : text
        if digits.hasPrefix("0x") { return digits == text ? UInt64(digits.dropFirst(2), radix: 16).map(String.init) : nil }
        let whole = digits.hasPrefix(".") ? "0" + digits : digits
        return isNumber(Array(whole.utf8)) ? (isNegative ? "-" : "") + whole : nil
    }

    private static func isNumber(_ digits: [UInt8]) -> Bool {
        var index = 0
        func skipDigits() -> Bool {
            let start = index
            while index < digits.count, isDigit(digits[index]) { index += 1 }
            return index > start
        }
        guard skipDigits(), index == 1 || digits[0] != Byte.zero else { return false }
        if index < digits.count, digits[index] == Byte.period {
            index += 1
            guard skipDigits() else { return false }
        }
        if index < digits.count, digits[index] | 0x20 == UInt8(ascii: "e") {
            index += 1
            if index < digits.count, digits[index] == Byte.plus || digits[index] == Byte.minus { index += 1 }
            guard skipDigits() else { return false }
        }
        return index == digits.count
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (Byte.zero...Byte.nine).contains(byte)
    }
}

extension YAMLReader {
    private static let escapes: [UInt8: UInt32] = [
        UInt8(ascii: "0"): 0, UInt8(ascii: "a"): 7, UInt8(ascii: "b"): 8, UInt8(ascii: "t"): 9, Byte.tab: 9,
        UInt8(ascii: "n"): 10, UInt8(ascii: "v"): 11, UInt8(ascii: "f"): 12, UInt8(ascii: "r"): 13,
        UInt8(ascii: "e"): 27, Byte.space: 0x20, Byte.quote: 0x22, Byte.slash: 0x2F, Byte.backslash: 0x5C,
        UInt8(ascii: "N"): 0x85, UInt8(ascii: "_"): 0xA0, UInt8(ascii: "L"): 0x2028, UInt8(ascii: "P"): 0x2029
    ]
    private static let escapeLengths: [UInt8: Int] = [UInt8(ascii: "x"): 2, UInt8(ascii: "u"): 4, UInt8(ascii: "U"): 8]
    private static let plainIndicators: Set<UInt8> = flowIndicators.union([
        Byte.hash, Byte.ampersand, Byte.asterisk, Byte.exclamation, Byte.pipe, Byte.greater, Byte.apostrophe,
        Byte.quote, Byte.percent, Byte.at, Byte.backtick
    ])

    mutating func readPlain(minimumColumn: Int) throws -> String {
        guard let first = current, !YAMLReader.plainIndicators.contains(first), !isBareIndicator(first) else {
            throw unexpectedCharacter()
        }
        var output: [UInt8] = []
        while true {
            let start = position
            var end = start
            while !endsPlain(at: position) {
                position += 1
                if !YAMLReader.isBlank(bytes[position - 1]) { end = position }
            }
            output += bytes[start..<end]
            guard current != nil, YAMLReader.isBreak(current) else {
                position = end
                return String(decoding: output, as: UTF8.self)
            }
            let previousLine = lineStart
            var lines = 0
            while current != nil, YAMLReader.isBreak(current) {
                skipBreak()
                lines += 1
                skipBlanks()
            }
            let isOutside = flowDepth > 0 ? endsPlain(at: position) : column < minimumColumn
            if current == nil || current == Byte.hash || isAtMarker || isOutside {
                (position, lineStart) = (end, previousLine)
                return String(decoding: output, as: UTF8.self)
            }
            if flowDepth == 0 {
                if bytes[lineStart..<(lineStart + minimumColumn)].contains(Byte.tab) {
                    throw failure(.tabIndentation, at: lineStart)
                }
                if startsKey() { throw failure(.badIndentation, at: position) }
            }
            appendFold(of: lines, to: &output)
        }
    }

    private func isBareIndicator(_ byte: UInt8) -> Bool {
        guard byte == Byte.minus || byte == Byte.question || byte == Byte.colon else { return false }
        return YAMLReader.isEnd(self.byte(at: position + 1)) || (flowDepth > 0 && isFlowIndicator(at: position + 1))
    }

    private func endsPlain(at index: Int) -> Bool {
        guard let byte = byte(at: index), !YAMLReader.isBreak(byte) else { return true }
        switch byte {
        case Byte.colon:
            return YAMLReader.isEnd(self.byte(at: index + 1)) || (flowDepth > 0 && isFlowIndicator(at: index + 1))
        case Byte.hash:
            return YAMLReader.isBlank(self.byte(at: index - 1))
        default:
            return flowDepth > 0 && YAMLReader.flowIndicators.contains(byte)
        }
    }

    private func appendFold(of lines: Int, to output: inout [UInt8]) {
        if lines == 1 {
            output.append(Byte.space)
        } else {
            output += Array(repeating: Byte.lineFeed, count: lines - 1)
        }
    }

    mutating func readQuoted() throws -> String {
        let opening = position
        let quote = bytes[position]
        position += 1
        var output: [UInt8] = []
        while true {
            guard let byte = current else { throw failure(.unexpectedEnd, at: opening) }
            if byte == quote {
                position += 1
                guard quote == Byte.apostrophe, current == quote else { return String(decoding: output, as: UTF8.self) }
                output.append(quote)
                position += 1
            } else if YAMLReader.isEnd(byte) {
                try foldQuotedLines(into: &output)
            } else if byte == Byte.backslash, quote == Byte.quote {
                try readEscape(into: &output)
            } else {
                output.append(byte)
                position += 1
            }
        }
    }

    private mutating func foldQuotedLines(into output: inout [UInt8]) throws {
        let start = position
        skipBlanks()
        guard YAMLReader.isBreak(current) else {
            output += bytes[start..<position]
            return
        }
        appendFold(of: max(try skipQuotedLines(), 1), to: &output)
    }

    private mutating func skipQuotedLines() throws -> Int {
        var lines = 0
        while current != nil, YAMLReader.isBreak(current) {
            skipBreak()
            lines += 1
            if isAtMarker { throw unexpectedCharacter() }
            skipBlanks()
        }
        return lines
    }

    private mutating func readEscape(into output: inout [UInt8]) throws {
        let start = position
        position += 1
        guard let code = current else { throw failure(.unexpectedEnd, at: start) }
        if YAMLReader.isBreak(code) {
            let lines = try skipQuotedLines()
            output += Array(repeating: Byte.lineFeed, count: lines - 1)
            return
        }
        position += 1
        var scalar = YAMLReader.escapes[code]
        if let length = YAMLReader.escapeLengths[code] {
            scalar = readHexadecimal(length)
            if let high = scalar, (0xD800..<0xDC00).contains(high), code == UInt8(ascii: "u"),
               current == Byte.backslash, byte(at: position + 1) == code {
                position += 2
                scalar = readHexadecimal(length).flatMap { low in
                    (0xDC00..<0xE000).contains(low) ? 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00) : nil
                }
            }
        }
        guard let character = scalar.flatMap(Unicode.Scalar.init) else { throw failure(.invalidEscape, at: start) }
        output += Array(String(Character(character)).utf8)
    }

    private mutating func readHexadecimal(_ length: Int) -> UInt32? {
        guard position + length <= bytes.count else { return nil }
        let digits = bytes[position..<(position + length)]
        guard digits.allSatisfy({ isHexadecimal($0) }) else { return nil }
        position += length
        return UInt32(text((position - length)..<position), radix: 16)
    }

    private func isHexadecimal(_ byte: UInt8) -> Bool {
        (Byte.zero...Byte.nine).contains(byte) || (0x61...0x66).contains(byte | 0x20)
    }

    mutating func readBlockScalar(minimumColumn: Int) throws -> String {
        let isFolded = current == Byte.greater
        position += 1
        var chomping: UInt8?
        var indentation: Int?
        for _ in 0..<2 {
            guard let byte = current else { break }
            if byte == Byte.plus || byte == Byte.minus, chomping == nil {
                chomping = byte
                position += 1
            } else if byte != Byte.zero, (Byte.zero...Byte.nine).contains(byte), indentation == nil {
                indentation = max(minimumColumn - 1, 0) + Int(byte - Byte.zero)
                position += 1
            }
        }
        skipBlanks()
        skipComment()
        guard YAMLReader.isBreak(current) else { throw unexpectedCharacter() }
        skipBreak()
        let (lines, endsWithBreak) = readBlockLines(
            indentation: indentation ?? blockIndentation(minimumColumn: minimumColumn)
        )
        return join(lines, isFolded: isFolded, chomping: chomping, endsWithBreak: endsWithBreak)
    }

    private func blockIndentation(minimumColumn: Int) -> Int {
        var index = position
        var widest = 0
        while index < bytes.count {
            let start = index
            while byte(at: index) == Byte.space { index += 1 }
            let width = index - start
            guard YAMLReader.isBreak(byte(at: index)) else {
                let isMarker = width == 0 && minimumColumn == 0 && (text(start..<min(start + 3, bytes.count)) == "---"
                    || text(start..<min(start + 3, bytes.count)) == "...")
                return isMarker || width < minimumColumn ? max(widest, minimumColumn) : width
            }
            widest = max(widest, width)
            if byte(at: index) == Byte.carriageReturn { index += 1 }
            if byte(at: index) == Byte.lineFeed { index += 1 }
        }
        return max(widest, minimumColumn)
    }

    private mutating func readBlockLines(indentation: Int) -> (lines: [Range<Int>], endsWithBreak: Bool) {
        var lines: [Range<Int>] = []
        while position < bytes.count {
            var start = position
            while start < position + indentation, byte(at: start) == Byte.space { start += 1 }
            let isInside = YAMLReader.isBreak(byte(at: start)) || start == position + indentation
            guard isInside, indentation > 0 || !isAtMarker else { break }
            var end = start
            while !YAMLReader.isBreak(byte(at: end)) { end += 1 }
            lines.append(start..<end)
            position = end
            guard end < bytes.count else { return (lines, false) }
            skipBreak()
        }
        return (lines, true)
    }

    private func join(_ ranges: [Range<Int>], isFolded: Bool, chomping: UInt8?, endsWithBreak: Bool) -> String {
        let trailing = ranges.reversed().prefix { $0.isEmpty }.count
        var output: [UInt8] = []
        var previousIsIndented: Bool?
        var skipped = 0
        for range in ranges.dropLast(trailing) {
            guard !range.isEmpty else {
                skipped += 1
                continue
            }
            let isIndented = YAMLReader.isBlank(bytes[range.lowerBound])
            if let previousIsIndented {
                let folds = isFolded && !previousIsIndented && !isIndented
                if folds, skipped == 0 {
                    output.append(Byte.space)
                } else {
                    output += Array(repeating: Byte.lineFeed, count: folds ? skipped : skipped + 1)
                }
            } else {
                output += Array(repeating: Byte.lineFeed, count: skipped)
            }
            output += bytes[range]
            previousIsIndented = isIndented
            skipped = 0
        }
        if ranges.count > trailing, chomping != Byte.minus, trailing > 0 || endsWithBreak { output.append(Byte.lineFeed) }
        if chomping == Byte.plus { output += Array(repeating: Byte.lineFeed, count: trailing) }
        return String(decoding: output, as: UTF8.self)
    }
}
