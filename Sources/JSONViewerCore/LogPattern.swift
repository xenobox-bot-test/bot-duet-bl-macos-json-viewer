public struct LogPattern: Hashable, Sendable {
    private static let maximumLength = 400
    private static let placeholder = UInt8(ascii: "#")
    private static let joints: Set<UInt8> = [Byte.period, Byte.comma, Byte.colon]
    private static let identifierDashes: Set<Int> = [8, 13, 18, 23]
    private static let identifierLength = 36
    private static let shortestCode = 6

    public let text: String
    public let level: LogLevel?

    public init(of entry: LogEntry) {
        text = LogPattern.text(of: entry.message)
        level = entry.level
    }

    public static func patterns(of entries: [LogEntry]) -> Set<LogPattern> {
        Set(entries.lazy.filter { !$0.isContinuation }.map(LogPattern.init(of:)))
    }

    static func text(of message: String) -> String {
        var message = message
        return message.withUTF8 { bytes in
            var end = min(bytes.count, maximumLength)
            while end < bytes.count, end > 0, bytes[end] & 0xC0 == 0x80 { end -= 1 }
            return String(decoding: replaceNumbers(in: UnsafeBufferPointer(rebasing: bytes[..<end])), as: UTF8.self)
        }
    }

    private static func replaceNumbers(in bytes: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            guard isWord(bytes[index]) else {
                output.append(bytes[index])
                index += 1
                continue
            }
            if isIdentifier(bytes, at: index) {
                addPlaceholder(to: &output)
                index += identifierLength
                continue
            }
            var end = index + 1
            while end < bytes.count, isWord(bytes[end]) { end += 1 }
            addWord(bytes[index..<end], to: &output)
            index = end
        }
        return output
    }

    private static func addWord(_ word: Slice<UnsafeBufferPointer<UInt8>>, to output: inout [UInt8]) {
        guard word.contains(where: isDigit) else {
            output.append(contentsOf: word)
            return
        }
        if isCode(word) {
            addPlaceholder(to: &output)
            return
        }
        for byte in word {
            if !isDigit(byte) {
                output.append(byte)
            } else if output.last != placeholder {
                addPlaceholder(to: &output)
            }
        }
    }

    private static func addPlaceholder(to output: inout [UInt8]) {
        if output.count > 1, let joint = output.last, joints.contains(joint), output[output.count - 2] == placeholder {
            output.removeLast()
        }
        if output.last != placeholder { output.append(placeholder) }
    }

    private static func isCode(_ word: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        guard word.allSatisfy({ $0 < 0x80 }) else { return false }
        if word.starts(with: [Byte.zero, UInt8(ascii: "x")]) { return true }
        guard word.count >= shortestCode else { return false }
        let changes = zip(word, word.dropFirst()).filter { isDigit($0) != isDigit($1) }.count
        return changes > 1 || word.allSatisfy(isHexadecimal)
    }

    private static func isIdentifier(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> Bool {
        let end = start + identifierLength
        guard end <= bytes.count, bytes[start + 8] == Byte.minus, end == bytes.count || !isWord(bytes[end]) else {
            return false
        }
        return (0..<identifierLength).allSatisfy { offset in
            let byte = bytes[start + offset]
            return identifierDashes.contains(offset) ? byte == Byte.minus : isHexadecimal(byte)
        }
    }

    private static func isWord(_ byte: UInt8) -> Bool {
        byte >= 0x80 || isDigit(byte) || (0x41...0x5A).contains(byte & 0xDF)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (Byte.zero...Byte.nine).contains(byte)
    }

    private static func isHexadecimal(_ byte: UInt8) -> Bool {
        isDigit(byte) || (0x41...0x46).contains(byte & 0xDF)
    }
}
