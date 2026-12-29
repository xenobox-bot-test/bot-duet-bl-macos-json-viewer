import Foundation
import zlib

public enum GzipError: LocalizedError, Hashable, Sendable {
    case damaged
    case cutOff
    case tooLarge(limit: Int)

    public var errorDescription: String? {
        switch self {
        case .damaged:
            return localized("The compressed data is damaged.")
        case .cutOff:
            return localized("The compressed file ends too early. It may still be downloading.")
        case .tooLarge(let limit):
            return localized("The file is larger than \(limit / 1_048_576) MB when unpacked.")
        }
    }
}

public struct GzipDecoder: Sendable {
    public static let defaultLimit = 1_073_741_824
    private static let signature: [UInt8] = [0x1F, 0x8B, 0x08]
    private static let chunkLength = 1_048_576

    private let limit: Int
    private let windowBits: Int32

    public init(limit: Int = GzipDecoder.defaultLimit) {
        self.init(limit: limit, windowBits: MAX_WBITS + 16)
    }

    init(limit: Int, windowBits: Int32) {
        self.limit = limit
        self.windowBits = windowBits
    }

    public static func canDecode(_ data: Data) -> Bool {
        data.starts(with: signature)
    }

    public static func contentName(for fileName: String) -> String {
        guard fileName.lowercased().hasSuffix(".gz"), fileName.count > 3 else { return fileName }
        return String(fileName.dropLast(3))
    }

    public func decode(_ data: Data, onProgress: (Int) throws -> Void = { _ in }) throws -> Data {
        let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        stream.initialize(to: z_stream())
        defer {
            stream.deinitialize(count: 1)
            stream.deallocate()
        }
        let version = inflateInit2_(stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard version == Z_OK else { throw GzipError.damaged }
        defer { inflateEnd(stream) }
        return try data.withUnsafeBytes { try decode($0, with: stream, onProgress: onProgress) }
    }

    private func decode(
        _ input: UnsafeRawBufferPointer,
        with stream: UnsafeMutablePointer<z_stream>,
        onProgress: (Int) throws -> Void
    ) throws -> Data {
        guard let start = input.bindMemory(to: UInt8.self).baseAddress else { throw GzipError.cutOff }
        var output = Data()
        var chunk = [UInt8](repeating: 0, count: Self.chunkLength)
        var position = 0
        while true {
            let available = min(input.count - position, Self.chunkLength)
            stream.pointee.next_in = UnsafeMutablePointer(mutating: start + position)
            stream.pointee.avail_in = UInt32(available)
            let (status, produced) = chunk.withUnsafeMutableBufferPointer { buffer in
                stream.pointee.next_out = buffer.baseAddress
                stream.pointee.avail_out = UInt32(buffer.count)
                let status = inflate(stream, Z_NO_FLUSH)
                return (status, buffer.count - Int(stream.pointee.avail_out))
            }
            position += available - Int(stream.pointee.avail_in)
            guard output.count + produced <= limit else { throw GzipError.tooLarge(limit: limit) }
            output.append(contentsOf: chunk[..<produced])
            try onProgress(position)
            switch status {
            case Z_OK:
                continue
            case Z_STREAM_END:
                guard input[position...].starts(with: Self.signature) else { return output }
                inflateReset(stream)
            case Z_BUF_ERROR:
                throw GzipError.cutOff
            default:
                throw GzipError.damaged
            }
        }
    }
}
