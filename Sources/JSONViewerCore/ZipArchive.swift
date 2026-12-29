import Foundation
import zlib

public enum ZipError: LocalizedError, Hashable, Sendable {
    case damaged
    case encrypted
    case unsupported

    public var errorDescription: String? {
        switch self {
        case .damaged:
            return localized("The zip file is damaged or is still downloading.")
        case .encrypted:
            return localized("The zip file needs a password. Unpack it in Finder first.")
        case .unsupported:
            return localized("The zip file uses a kind of compression that cannot be read here. Unpack it in Finder first.")
        }
    }
}

public struct ZipArchive: Sendable {
    public struct Entry: Hashable, Sendable {
        public let path: String
        public let size: Int
        public let modified: Date?
        let storedSize: Int
        let offset: Int
        let method: Int
        let checksum: Int
        let isEncrypted: Bool
    }

    private enum Signature {
        static let end = 0x0605_4B50
        static let entry = 0x0201_4B50
        static let content = 0x0403_4B50
    }

    private static let endLength = 22
    private static let entryLength = 46
    private static let contentLength = 30
    private static let longestComment = 65_535
    private static let largestValue = 0xFFFF_FFFF

    public let entries: [Entry]
    private let bytes: ZipBytes

    public init(_ data: Data) throws {
        let bytes = ZipBytes(data: data)
        let end = try ZipArchive.end(of: bytes)
        let count = try bytes.short(at: end + 10)
        var position = try bytes.long(at: end + 16)
        guard count != 0xFFFF, position != ZipArchive.largestValue else { throw ZipError.unsupported }
        var entries: [Entry] = []
        for _ in 0..<count {
            guard try bytes.long(at: position) == Signature.entry else { throw ZipError.damaged }
            let nameLength = try bytes.short(at: position + 28)
            let name = try bytes.slice(at: position + ZipArchive.entryLength, count: nameLength)
            let storedSize = try bytes.long(at: position + 20)
            let size = try bytes.long(at: position + 24)
            guard storedSize != ZipArchive.largestValue, size != ZipArchive.largestValue else { throw ZipError.unsupported }
            if let path = ZipArchive.safePath(ZipArchive.text(of: name)) {
                entries.append(Entry(
                    path: path,
                    size: size,
                    modified: ZipArchive.date(day: try bytes.short(at: position + 14), time: try bytes.short(at: position + 12)),
                    storedSize: storedSize,
                    offset: try bytes.long(at: position + 42),
                    method: try bytes.short(at: position + 10),
                    checksum: try bytes.long(at: position + 16),
                    isEncrypted: try bytes.short(at: position + 8) & 1 == 1
                ))
            }
            let extraLength = try bytes.short(at: position + 30)
            let commentLength = try bytes.short(at: position + 32)
            position += ZipArchive.entryLength + nameLength + extraLength + commentLength
        }
        self.entries = entries
        self.bytes = bytes
    }

    public func contents(of entry: Entry, limit: Int = GzipDecoder.defaultLimit) throws -> Data {
        guard !entry.isEncrypted else { throw ZipError.encrypted }
        guard try bytes.long(at: entry.offset) == Signature.content else { throw ZipError.damaged }
        let nameLength = try bytes.short(at: entry.offset + 26)
        let extraLength = try bytes.short(at: entry.offset + 28)
        let start = entry.offset + ZipArchive.contentLength + nameLength + extraLength
        let stored = try bytes.slice(at: start, count: entry.storedSize)
        let contents: Data
        switch entry.method {
        case 0:
            guard stored.count <= limit else { throw GzipError.tooLarge(limit: limit) }
            contents = stored
        case 8:
            contents = try GzipDecoder(limit: limit, windowBits: -MAX_WBITS).decode(stored)
        default:
            throw ZipError.unsupported
        }
        guard ZipArchive.checksum(of: contents) == entry.checksum else { throw ZipError.damaged }
        return contents
    }

    private static func end(of bytes: ZipBytes) throws -> Int {
        var position = bytes.count - endLength
        let first = max(position - longestComment, 0)
        while position >= first {
            if try bytes.long(at: position) == Signature.end { return position }
            position -= 1
        }
        throw ZipError.damaged
    }

    private static func safePath(_ name: String) -> String? {
        let parts = name.split { $0 == "/" || $0 == "\\" }.filter { $0 != "." }
        guard !name.hasSuffix("/"), !name.hasSuffix("\\"), !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.joined(separator: "/")
    }

    private static func text(of name: Data) -> String {
        if let text = String(data: name, encoding: .utf8) { return text }
        let korean = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue))
        return String(data: name, encoding: String.Encoding(rawValue: korean)) ?? String(decoding: name, as: UTF8.self)
    }

    private static func date(day: Int, time: Int) -> Date? {
        guard day != 0 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(
            year: 1980 + day >> 9,
            month: day >> 5 & 15,
            day: day & 31,
            hour: time >> 11,
            minute: time >> 5 & 63,
            second: (time & 31) * 2
        ))
    }

    private static func checksum(of data: Data) -> Int {
        data.withUnsafeBytes { bytes in
            var sum = crc32(0, nil, 0)
            var start = 0
            while start < bytes.count {
                let length = min(bytes.count - start, 1 << 30)
                sum = crc32(sum, bytes.bindMemory(to: UInt8.self).baseAddress.map { $0 + start }, UInt32(length))
                start += length
            }
            return Int(sum)
        }
    }
}

private struct ZipBytes: Sendable {
    let data: Data

    var count: Int {
        data.count
    }

    func short(at position: Int) throws -> Int {
        try number(at: position, length: 2)
    }

    func long(at position: Int) throws -> Int {
        try number(at: position, length: 4)
    }

    func slice(at position: Int, count length: Int) throws -> Data {
        guard position >= 0, position + length <= data.count else { throw ZipError.damaged }
        let start = data.startIndex + position
        return data.subdata(in: start..<(start + length))
    }

    private func number(at position: Int, length: Int) throws -> Int {
        guard position >= 0, position + length <= data.count else { throw ZipError.damaged }
        let start = data.startIndex + position
        return (0..<length).reduce(0) { $0 | Int(data[start + $1]) << (8 * $1) }
    }
}
