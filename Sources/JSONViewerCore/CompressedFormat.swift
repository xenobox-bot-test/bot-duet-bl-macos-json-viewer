import Foundation

public enum CompressedFormat: CaseIterable, Hashable, Sendable {
    case gzip
    case bzip2
    case xz
    case zstd

    public init?(_ data: Data) {
        guard let format = CompressedFormat.allCases.first(where: { data.starts(with: $0.signature) }) else { return nil }
        self = format
    }

    public static func contentName(for fileName: String) -> String {
        let ending = allCases.lazy.map { ".\($0.fileExtension)" }.first { fileName.lowercased().hasSuffix($0) }
        guard let ending, fileName.count > ending.count else { return fileName }
        return String(fileName.dropLast(ending.count))
    }

    public func decode(
        _ data: Data,
        limit: Int = GzipDecoder.defaultLimit,
        onProgress: (Int) throws -> Void = { _ in }
    ) throws -> Data {
        switch self {
        case .gzip:
            return try GzipDecoder(limit: limit).decode(data, onProgress: onProgress)
        case .bzip2:
            return try Bzip2Decoder(limit: limit).decode(data, signature: signature, onProgress: onProgress)
        case .xz:
            return try XZDecoder(limit: limit).decode(data, signature: signature, onProgress: onProgress)
        case .zstd:
            return try ZstdDecoder(limit: limit).decode(data, onProgress: onProgress)
        }
    }

    private var fileExtension: String {
        switch self {
        case .gzip:
            return "gz"
        case .bzip2:
            return "bz2"
        case .xz:
            return "xz"
        case .zstd:
            return "zst"
        }
    }

    private var signature: [UInt8] {
        switch self {
        case .gzip:
            return [0x1F, 0x8B, 0x08]
        case .bzip2:
            return [0x42, 0x5A, 0x68]
        case .xz:
            return [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]
        case .zstd:
            return [0x28, 0xB5, 0x2F, 0xFD]
        }
    }
}
