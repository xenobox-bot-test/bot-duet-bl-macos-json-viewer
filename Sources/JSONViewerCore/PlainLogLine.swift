struct PlainLogLine {
    let timestamp: String?
    let time: LogTime?
    let level: LogLevel?
    let message: String
    let isIndented: Bool

    init(_ text: String) {
        var text = text
        let line = text.withUTF8 { bytes -> PlainLogLine? in
            bytes.contains(Byte.escape) ? nil : PlainLogLine(bytes: bytes)
        }
        self = line ?? PlainLogLine.withoutColorCodes(text)
    }

    private init(bytes: UnsafeBufferPointer<UInt8>) {
        let scanner = LogLineScanner(bytes: bytes)
        let start = scanner.skipBlanks(from: 0)
        isIndented = start > 0
        let time = scanner.timestamp(at: start) ?? (start == 0 ? scanner.laterTimestamp() : nil)
        timestamp = time.map { String(decoding: UnsafeBufferPointer(rebasing: bytes[$0]), as: UTF8.self) }
        self.time = time.flatMap { LogTimeParser(bytes: UnsafeBufferPointer(rebasing: bytes[$0])).read()?.time }
        let startsWithTime = time.map { $0.lowerBound <= start + 1 } ?? false
        let contentStart = startsWithTime ? scanner.skipClosing(from: time?.upperBound ?? start) : start
        level = scanner.level(
            from: contentStart,
            onlyFirstWord: isIndented && !startsWithTime,
            followsTime: startsWithTime
        )
        let messageStart = startsWithTime ? contentStart : 0
        message = String(decoding: UnsafeBufferPointer(rebasing: bytes[messageStart...]), as: UTF8.self)
    }

    private static func withoutColorCodes(_ text: String) -> PlainLogLine {
        var plain: [UInt8] = []
        var codes = text.utf8.makeIterator()
        while let byte = codes.next() {
            guard byte == Byte.escape else {
                plain.append(byte)
                continue
            }
            guard codes.next() == Byte.leftBracket else { continue }
            while let code = codes.next(), !(0x40...0x7E).contains(code) {}
        }
        return plain.withUnsafeBufferPointer { PlainLogLine(bytes: $0) }
    }
}

struct LogLineScanner {
    private static let levelScanLength = 120
    private static let laterTimestampScanLength = 100
    private static let levelKeys: Set<String> = ["level", "lvl", "severity", "loglevel"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

    let bytes: UnsafeBufferPointer<UInt8>

    func skipBlanks(from start: Int) -> Int {
        var index = start
        while isBlank(at: index) { index += 1 }
        return index
    }

    func skipClosing(from start: Int) -> Int {
        skipBlanks(from: byte(at: start) == Byte.rightBracket ? start + 1 : start)
    }

    func timestamp(at position: Int) -> Range<Int>? {
        let start = byte(at: position) == Byte.leftBracket ? position + 1 : position
        let end = datedTime(at: start) ?? namedMonthTime(at: start) ?? time(at: start)
        return end.map { start..<$0 }
    }

    func laterTimestamp() -> Range<Int>? {
        if let word = firstWord(from: 0), isLevel(word) {
            let next = skipBlanks(from: skipClosing(from: word.upperBound))
            if let found = timestamp(at: next) { return found }
        }
        let limit = min(bytes.count, LogLineScanner.laterTimestampScanLength)
        guard let bracket = bytes[..<limit].firstIndex(of: Byte.leftBracket) else { return nil }
        let start = bracket + 1
        return (datedTime(at: start) ?? accessLogTime(at: start)).map { start..<$0 }
    }

    func level(from start: Int, onlyFirstWord: Bool, followsTime: Bool) -> LogLevel? {
        let limit = min(bytes.count, start + LogLineScanner.levelScanLength)
        var index = start
        var isFirst = true
        while index < limit {
            guard isLetter(at: index) else {
                index += 1
                continue
            }
            let word = letters(from: index)
            if let level = self.level(of: word, isFirst: isFirst, followsTime: followsTime) { return level }
            if onlyFirstWord { return nil }
            isFirst = false
            index = word.upperBound
        }
        return nil
    }

    private func level(of word: Range<Int>, isFirst: Bool, followsTime: Bool) -> LogLevel? {
        guard (3...11).contains(word.count) else { return nil }
        let previous = byte(at: word.lowerBound - 1)
        let opening = byte(at: lastNonBlank(before: word.lowerBound))
        let next = byte(at: word.upperBound)
        if next == Byte.equals {
            guard LogLineScanner.levelKeys.contains(text(word).lowercased()) else { return nil }
            let quote = byte(at: word.upperBound + 1) == Byte.quote ? 1 : 0
            return LogLevel(name: text(letters(from: word.upperBound + 1 + quote)))
        }
        guard previous != Byte.underscore, next != Byte.underscore else { return nil }
        let isUppercase = bytes[word].allSatisfy { $0 < 0x61 }
        let isBracketed = (opening == Byte.leftBracket || previous == Byte.colon)
            && byte(at: skipBlanks(from: word.upperBound)) == Byte.rightBracket
        let isAngled = isFirst && previous == Byte.less && next == Byte.greater
        let isLeading = isFirst && (next == Byte.colon || (followsTime && isBlank(at: word.upperBound)))
        guard isUppercase || isBracketed || isAngled || isLeading else { return nil }
        return LogLevel(name: text(word))
    }

    private func firstWord(from start: Int) -> Range<Int>? {
        let word = letters(from: byte(at: start) == Byte.leftBracket ? start + 1 : start)
        return word.isEmpty ? nil : word
    }

    private func isLevel(_ word: Range<Int>) -> Bool {
        (3...11).contains(word.count) && LogLevel(name: text(word)) != nil
    }

    private func datedTime(at start: Int) -> Int? {
        guard hasDigits(4, at: start) else { return nil }
        let separator = byte(at: start + 4)
        guard separator == Byte.minus || separator == Byte.slash,
              hasDigits(2, at: start + 5),
              byte(at: start + 7) == separator,
              hasDigits(2, at: start + 8) else { return nil }
        let gap = byte(at: start + 10)
        guard gap == Byte.space || gap == Byte.upperT else { return nil }
        return time(at: start + 11)
    }

    private func namedMonthTime(at start: Int) -> Int? {
        var index = start
        if isName(in: LogLineScanner.weekdays, at: index) {
            index = skipBlanks(from: index + 3)
        }
        guard isName(in: LogLineScanner.months, at: index), isBlank(at: index + 3) else { return nil }
        index = skipBlanks(from: index + 3)
        let day = digits(from: index)
        guard (1...2).contains(day.count), isBlank(at: day.upperBound) else { return nil }
        guard let end = time(at: skipBlanks(from: day.upperBound)) else { return nil }
        let year = digits(from: end + 1)
        return isBlank(at: end) && year.count == 4 && byte(at: year.upperBound) == Byte.rightBracket
            ? year.upperBound
            : end
    }

    private func accessLogTime(at start: Int) -> Int? {
        guard hasDigits(2, at: start), byte(at: start + 2) == Byte.slash,
              isName(in: LogLineScanner.months, at: start + 3), byte(at: start + 6) == Byte.slash,
              hasDigits(4, at: start + 7), byte(at: start + 11) == Byte.colon else { return nil }
        return time(at: start + 12)
    }

    private func time(at start: Int) -> Int? {
        guard hasDigits(2, at: start), byte(at: start + 2) == Byte.colon,
              hasDigits(2, at: start + 3), byte(at: start + 5) == Byte.colon,
              hasDigits(2, at: start + 6),
              !isDigit(at: start + 8), byte(at: start + 8) != Byte.colon else { return nil }
        var end = start + 8
        if byte(at: end) == Byte.period || byte(at: end) == Byte.comma {
            let fraction = digits(from: end + 1)
            if !fraction.isEmpty { end = fraction.upperBound }
        }
        return zoneEnd(from: end)
    }

    private func zoneEnd(from start: Int) -> Int {
        if byte(at: start) == Byte.upperZ, !isLetter(at: start + 1) { return start + 1 }
        let sign = byte(at: start) == Byte.space ? start + 1 : start
        guard byte(at: sign) == Byte.plus || byte(at: sign) == Byte.minus, hasDigits(2, at: sign + 1) else {
            return start
        }
        let minutes = byte(at: sign + 3) == Byte.colon ? sign + 4 : sign + 3
        if hasDigits(2, at: minutes), !isDigit(at: minutes + 2) { return minutes + 2 }
        return sign == start && !isDigit(at: sign + 3) ? sign + 3 : start
    }

    private func lastNonBlank(before end: Int) -> Int {
        var index = end - 1
        while isBlank(at: index) { index -= 1 }
        return index
    }

    private func isName(in names: [String], at start: Int) -> Bool {
        let word = letters(from: start)
        return word.count == 3 && names.contains(text(word).lowercased())
    }

    private func text(_ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
    }

    private func letters(from start: Int) -> Range<Int> {
        var end = start
        while isLetter(at: end) { end += 1 }
        return start..<end
    }

    private func digits(from start: Int) -> Range<Int> {
        var end = start
        while isDigit(at: end) { end += 1 }
        return start..<end
    }

    private func hasDigits(_ count: Int, at start: Int) -> Bool {
        (start..<start + count).allSatisfy(isDigit(at:))
    }

    private func isDigit(at index: Int) -> Bool {
        byte(at: index).map { (0x30...0x39).contains($0) } ?? false
    }

    private func isLetter(at index: Int) -> Bool {
        byte(at: index).map { (0x41...0x5A).contains($0 & 0xDF) } ?? false
    }

    private func isBlank(at index: Int) -> Bool {
        byte(at: index).map { $0 == Byte.space || $0 == Byte.tab } ?? false
    }

    private func byte(at index: Int) -> UInt8? {
        bytes.indices.contains(index) ? bytes[index] : nil
    }
}
