import Foundation

public enum JSONSource {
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

    mutating func range(of path: TreePath) -> Range<Int>? {
        skipWhitespace()
        for index in path {
            guard enterChild(at: index) else { return nil }
        }
        let start = position
        skipValue()
        return position > start ? start..<position : nil
    }

    private mutating func enterChild(at index: Int) -> Bool {
        guard let opening = current, opening == Byte.leftBrace || opening == Byte.leftBracket else { return false }
        position += 1
        skipWhitespace()
        for remaining in stride(from: index, through: 0, by: -1) {
            if opening == Byte.leftBrace {
                guard current == Byte.quote else { return false }
                skipString()
                skipWhitespace()
                guard current == Byte.colon else { return false }
                position += 1
                skipWhitespace()
            }
            if remaining == 0 { return current != Byte.rightBracket }
            skipValue()
            skipWhitespace()
            guard current == Byte.comma else { return false }
            position += 1
            skipWhitespace()
        }
        return false
    }

    private var current: UInt8? {
        position < bytes.count ? bytes[position] : nil
    }

    private mutating func skipWhitespace() {
        while let byte = current, SourceScanner.isWhitespace(byte) { position += 1 }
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
