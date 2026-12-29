import Foundation

public struct JSONSourceItem: Equatable, Sendable {
    public let key: Range<Int>?
    public let value: Range<Int>
    public let removal: Range<Int>
    public let separator: Range<Int>

    public var whole: Range<Int> {
        (key?.lowerBound ?? value.lowerBound)..<value.upperBound
    }
}

public enum JSONSource {
    public static func item(at path: TreePath, in text: String) -> JSONSourceItem? {
        var text = text
        return text.withUTF8 { bytes in
            var scanner = SourceScanner(bytes: bytes)
            return scanner.item(at: path)
        }
    }

    public static func insertion(
        of value: String,
        key: String?,
        afterItems count: Int,
        at path: TreePath,
        in text: String
    ) -> (range: Range<Int>, source: String)? {
        guard count > 0 else {
            guard let container = utf8Range(of: path, in: text), container.count >= 2 else { return nil }
            let member = key.map { JSONFormatter.quoted($0) + ": " } ?? ""
            let end = container.upperBound - 1
            let inside = (container.lowerBound + 1)..<end
            let hasComment = self.text(in: inside, of: text).contains("/")
            return (hasComment ? end..<end : inside, member + value)
        }
        guard let last = item(at: path + [count - 1], in: text) else { return nil }
        let colon = last.key.map { key in
            let source = self.text(in: key.upperBound..<last.value.lowerBound, of: text)
            return source.contains("/") ? ": " : source
        } ?? ""
        let member = key.map { JSONFormatter.quoted($0) + colon } ?? ""
        let end = last.value.upperBound
        return (end..<end, "," + spacing(in: last.separator, of: text) + member + value)
    }

    public static func insertion(
        of value: String,
        beforeItem index: Int,
        ofListAt path: TreePath,
        in text: String
    ) -> (range: Range<Int>, source: String)? {
        guard let item = item(at: path + [index], in: text) else { return nil }
        let start = item.whole.lowerBound
        return (start..<start, value + "," + spacing(in: item.separator, of: text))
    }

    public static func source(for value: JSONValue, at offset: Int, in text: String) -> String {
        guard value.childCount > 0, let unit = indentation(of: text) else {
            return JSONFormatter(style: .compact).string(from: value)
        }
        let start = text.utf8.index(text.startIndex, offsetBy: min(offset, text.utf8.count))
        let before = text.utf8[..<start]
        let lineStart = before.lastIndex(of: Byte.lineFeed).map(before.index(after:)) ?? before.startIndex
        let indent = blanks(in: before[lineStart...])
        return JSONFormatter(style: .pretty(indent: unit)).string(from: value).replacing("\n", with: "\n" + indent)
    }

    private static func indentation(of text: String) -> String? {
        var rest = text.utf8[...]
        while let lineFeed = rest.firstIndex(of: Byte.lineFeed) {
            rest = rest[rest.index(after: lineFeed)...]
            let indent = blanks(in: rest)
            if !indent.isEmpty { return indent }
        }
        return nil
    }

    private static func blanks(in line: Substring.UTF8View) -> String {
        String(decoding: Array(line.prefix { $0 == Byte.space || $0 == Byte.tab }), as: UTF8.self)
    }

    public static func exchange(
        _ path: TreePath,
        withNext next: TreePath,
        in text: String
    ) -> (range: Range<Int>, source: String)? {
        guard let first = item(at: path, in: text)?.whole, let second = item(at: next, in: text)?.whole,
              first.upperBound <= second.lowerBound else { return nil }
        let between = self.text(in: first.upperBound..<second.lowerBound, of: text)
        let source = self.text(in: second, of: text) + between + self.text(in: first, of: text)
        return (first.lowerBound..<second.upperBound, source)
    }

    public static func spacing(in range: Range<Int>, of text: String) -> String {
        let source = self.text(in: range, of: text)
        guard source.contains("/") else { return source }
        let lastLine = source.lastIndex(where: \.isNewline).map { String(source[$0...]) } ?? " "
        return lastLine.contains("/") ? "\n" : lastLine
    }

    public static func text(in range: Range<Int>, of text: String) -> String {
        String(decoding: Array(text.utf8.dropFirst(range.lowerBound).prefix(range.count)), as: UTF8.self)
    }

    public static func value(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if (try? JSONParser().parse(trimmed)) != nil { return trimmed }
        guard let first = trimmed.first, !"{[\"".contains(first) else { return nil }
        return JSONFormatter.quoted(trimmed)
    }

    public static func utf8Range(of path: TreePath, in text: String) -> Range<Int>? {
        var text = text
        return text.withUTF8 { bytes in
            var scanner = SourceScanner(bytes: bytes)
            return scanner.range(of: path)
        }
    }

    public static func path(atUTF16Offset offset: Int, in text: String) -> TreePath? {
        var text = text
        return text.withUTF8 { bytes in
            guard let position = SourceScanner.utf8Offset(of: offset, in: bytes) else { return nil }
            var scanner = SourceScanner(bytes: bytes)
            return scanner.path(at: position)
        }
    }

    public static func utf16Range(of path: TreePath, in text: String) -> Range<Int>? {
        var text = text
        return text.withUTF8 { bytes in
            var scanner = SourceScanner(bytes: bytes)
            guard let range = scanner.range(of: path) else { return nil }
            let start = SourceScanner.utf16Length(of: bytes[..<range.lowerBound])
            return start..<(start + SourceScanner.utf16Length(of: bytes[range]))
        }
    }
}

private struct SourceScanner {
    let bytes: UnsafeBufferPointer<UInt8>
    private var position = 0
    private var gapStart = 0
    private var itemStart = 0
    private var previousEnd: Int?
    private var key: Range<Int>?

    init(bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { position = 3 }
    }

    static func utf16Length(of bytes: Slice<UnsafeBufferPointer<UInt8>>) -> Int {
        bytes.reduce(0) { length, byte in
            switch byte {
            case 0x80..<0xC0:
                return length
            case 0xF0...:
                return length + 2
            default:
                return length + 1
            }
        }
    }

    static func utf8Offset(of utf16Offset: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        var remaining = utf16Offset
        for (position, byte) in bytes.enumerated() where !(0x80..<0xC0).contains(byte) {
            if remaining <= 0 { return position }
            remaining -= byte >= 0xF0 ? 2 : 1
        }
        return remaining <= 0 ? bytes.count : nil
    }

    mutating func path(at offset: Int) -> TreePath {
        var path: TreePath = []
        skipWhitespace()
        while offset > position, let opening = current, opening == Byte.leftBrace || opening == Byte.leftBracket {
            position += 1
            skipWhitespace()
            guard let index = enterChild(around: offset, isObject: opening == Byte.leftBrace) else { return path }
            path.append(index)
        }
        return path
    }

    private mutating func enterChild(around offset: Int, isObject: Bool) -> Int? {
        var index = 0
        while offset >= position, let byte = current, byte != Byte.rightBrace, byte != Byte.rightBracket {
            if isObject {
                guard byte == Byte.quote else { return nil }
                skipString()
                skipWhitespace()
                guard current == Byte.colon else { return nil }
                position += 1
                skipWhitespace()
            }
            let start = position
            skipValue()
            guard position > start else { return nil }
            if offset <= position {
                position = start
                return index
            }
            skipWhitespace()
            guard current == Byte.comma else { return nil }
            position += 1
            index += 1
            skipWhitespace()
        }
        return nil
    }

    mutating func range(of path: TreePath) -> Range<Int>? {
        skipWhitespace()
        for index in path {
            guard enterChild(at: index) else { return nil }
        }
        let start = position
        skipValue()
        return position > start ? start..<position : nil
    }

    mutating func item(at path: TreePath) -> JSONSourceItem? {
        guard !path.isEmpty, let value = range(of: path) else { return nil }
        var separator = gapStart..<itemStart
        skipWhitespace()
        guard current == Byte.comma else {
            let removal = (previousEnd ?? itemStart)..<value.upperBound
            return JSONSourceItem(key: key, value: value, removal: removal, separator: separator)
        }
        position += 1
        let nextGapStart = position
        skipWhitespace()
        if previousEnd == nil { separator = nextGapStart..<position }
        return JSONSourceItem(key: key, value: value, removal: itemStart..<position, separator: separator)
    }

    private mutating func enterChild(at index: Int) -> Bool {
        guard let opening = current, opening == Byte.leftBrace || opening == Byte.leftBracket else { return false }
        position += 1
        previousEnd = nil
        gapStart = position
        skipWhitespace()
        for remaining in stride(from: index, through: 0, by: -1) {
            itemStart = position
            key = nil
            if opening == Byte.leftBrace {
                guard current == Byte.quote else { return false }
                skipString()
                key = itemStart..<position
                skipWhitespace()
                guard current == Byte.colon else { return false }
                position += 1
                skipWhitespace()
            }
            if remaining == 0 { return current != Byte.rightBracket }
            skipValue()
            previousEnd = position
            skipWhitespace()
            guard current == Byte.comma else { return false }
            position += 1
            gapStart = position
            skipWhitespace()
        }
        return false
    }

    private var current: UInt8? {
        position < bytes.count ? bytes[position] : nil
    }

    private mutating func skipWhitespace() {
        while let byte = current {
            if SourceScanner.isWhitespace(byte) {
                position += 1
            } else if let end = SourceComment.end(in: bytes, from: position) {
                position = end
            } else {
                return
            }
        }
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == Byte.space || byte == Byte.lineFeed || byte == Byte.carriageReturn || byte == Byte.tab
    }

    private mutating func skipString() {
        position += 1
        while let byte = current {
            position += byte == Byte.backslash ? 2 : 1
            if byte == Byte.quote { break }
        }
        position = min(position, bytes.count)
    }

    private mutating func skipValue() {
        var depth = 0
        while let byte = current {
            switch byte {
            case Byte.quote:
                skipString()
            case Byte.slash:
                guard let end = SourceComment.end(in: bytes, from: position) else {
                    position += 1
                    continue
                }
                guard depth > 0 else { return }
                position = end
                continue
            case Byte.leftBrace, Byte.leftBracket:
                depth += 1
                position += 1
            case Byte.rightBrace, Byte.rightBracket:
                guard depth > 0 else { return }
                depth -= 1
                position += 1
            default:
                if depth == 0, byte == Byte.comma || SourceScanner.isWhitespace(byte) { return }
                position += 1
                continue
            }
            if depth == 0 { return }
        }
    }
}
