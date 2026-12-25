import Foundation

public struct CSVParser: Sendable {
    private static let semicolon: UInt8 = 0x3B
    private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]

    public init() {}

    public func parse(_ text: String) throws -> JSONValue {
        try parse(Data(text.utf8))
    }

    public func parse(_ data: Data, onProgress: ParseProgressHandler? = nil) throws -> JSONValue {
        try data.withUnsafeBytes { raw in
            let all = raw.bindMemory(to: UInt8.self)
            let start = all.starts(with: CSVParser.byteOrderMark) ? CSVParser.byteOrderMark.count : 0
            let bytes = UnsafeBufferPointer(rebasing: all[start...])
            return try CSVParser.value(of: bytes, onProgress: onProgress)
        }
    }

    private static func value(of bytes: UnsafeBufferPointer<UInt8>, onProgress: ParseProgressHandler?) throws -> JSONValue {
        var reader = CSVReader(bytes: bytes, separator: separator(of: bytes))
        var keys = columnNames(reader.nextRow() ?? [])
        var rows: [JSONValue] = []
        var nextReport = ProgressStep.bytes
        while let fields = reader.nextRow() {
            if reader.position >= nextReport {
                try onProgress?(reader.position)
                nextReport = reader.position + ProgressStep.bytes
            }
            if fields.count == 1, fields[0].text.isEmpty { continue }
            while keys.count < fields.count { keys.append(unique("Column \(keys.count + 1)", in: keys)) }
            rows.append(.object(fields.enumerated().map { JSONMember(key: keys[$0.offset], value: $0.element.value) }))
        }
        return .array(rows)
    }

    private static func separator(of bytes: UnsafeBufferPointer<UInt8>) -> UInt8 {
        var counts: [UInt8: Int] = [:]
        var isQuoted = false
        for byte in bytes {
            if byte == Byte.quote { isQuoted.toggle() }
            if isQuoted { continue }
            if byte == Byte.lineFeed || byte == Byte.carriageReturn { break }
            counts[byte, default: 0] += 1
        }
        var best = Byte.comma
        for candidate in [Byte.tab, semicolon] where counts[candidate, default: 0] > counts[best, default: 0] {
            best = candidate
        }
        return best
    }

    private static func columnNames(_ fields: [CSVField]) -> [String] {
        var names: [String] = []
        for (index, field) in fields.enumerated() {
            let name = field.text.trimmingCharacters(in: .whitespaces)
            names.append(unique(name.isEmpty ? "Column \(index + 1)" : name, in: names))
        }
        return names
    }

    private static func unique(_ name: String, in names: [String]) -> String {
        var candidate = name
        var number = 2
        while names.contains(candidate) {
            candidate = "\(name) \(number)"
            number += 1
        }
        return candidate
    }
}

struct CSVField {
    let text: String
    let isQuoted: Bool

    var value: JSONValue {
        guard !isQuoted else { return .string(text) }
        switch text {
        case "":
            return .null
        case "true":
            return .bool(true)
        case "false":
            return .bool(false)
        default:
            return CSVField.isNumber(text) ? .number(JSONNumber(literal: text)) : .string(text)
        }
    }

    private static func isNumber(_ text: String) -> Bool {
        var bytes = text.utf8[...]
        func dropDigits() -> Int {
            let digits = bytes.prefix { $0 >= Byte.zero && $0 <= Byte.nine }.count
            bytes = bytes.dropFirst(digits)
            return digits
        }
        if bytes.first == Byte.minus { bytes = bytes.dropFirst() }
        let startsWithZero = bytes.first == Byte.zero
        let digits = dropDigits()
        guard digits > 0, digits == 1 || !startsWithZero else { return false }
        if bytes.first == Byte.period {
            bytes = bytes.dropFirst()
            guard dropDigits() > 0 else { return false }
        }
        if bytes.first == UInt8(ascii: "e") || bytes.first == UInt8(ascii: "E") {
            bytes = bytes.dropFirst()
            if bytes.first == Byte.plus || bytes.first == Byte.minus { bytes = bytes.dropFirst() }
            guard dropDigits() > 0 else { return false }
        }
        return bytes.isEmpty
    }
}

struct CSVReader {
    let bytes: UnsafeBufferPointer<UInt8>
    let separator: UInt8
    private(set) var position = 0

    init(bytes: UnsafeBufferPointer<UInt8>, separator: UInt8) {
        self.bytes = bytes
        self.separator = separator
    }

    mutating func nextRow() -> [CSVField]? {
        guard position < bytes.count else { return nil }
        var fields: [CSVField] = []
        while true {
            fields.append(nextField())
            guard position < bytes.count else { return fields }
            let byte = bytes[position]
            position += 1
            if byte == separator { continue }
            if byte == Byte.carriageReturn, position < bytes.count, bytes[position] == Byte.lineFeed { position += 1 }
            return fields
        }
    }

    private mutating func nextField() -> CSVField {
        guard position < bytes.count, bytes[position] == Byte.quote else {
            return CSVField(text: plainText(), isQuoted: false)
        }
        position += 1
        var content: [UInt8] = []
        while position < bytes.count {
            let byte = bytes[position]
            position += 1
            guard byte == Byte.quote else {
                content.append(byte)
                continue
            }
            guard position < bytes.count, bytes[position] == Byte.quote else { break }
            content.append(Byte.quote)
            position += 1
        }
        return CSVField(text: String(decoding: content, as: UTF8.self) + plainText(), isQuoted: true)
    }

    private mutating func plainText() -> String {
        let start = position
        while position < bytes.count {
            let byte = bytes[position]
            if byte == separator || byte == Byte.lineFeed || byte == Byte.carriageReturn { break }
            position += 1
        }
        return String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<position]), as: UTF8.self)
    }
}
