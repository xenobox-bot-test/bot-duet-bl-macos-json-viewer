import Foundation

struct ZstdDecoder {
    private static let magic = 0xFD2F_B528
    private static let skippableMagic = 0x184D_2A50
    private static let longestBlock = 131_072

    let limit: Int

    func decode(_ data: Data, onProgress: (Int) throws -> Void) throws -> Data {
        try data.withUnsafeBytes { input in
            var reader = ByteReader(input, whenEmpty: .cutOff)
            let output = OutputBytes(limit: limit)
            repeat {
                try decodeFrame(&reader, into: output, onProgress: onProgress)
            } while startsWithFrame(reader)
            return output.takeData()
        }
    }

    private func startsWithFrame(_ reader: ByteReader) -> Bool {
        var next = reader
        guard let magic = try? next.integer(4) else { return false }
        return magic == Self.magic || magic & ~0xF == Self.skippableMagic
    }

    private func decodeFrame(
        _ reader: inout ByteReader,
        into output: OutputBytes,
        onProgress: (Int) throws -> Void
    ) throws {
        let magic = try reader.integer(4)
        if magic & ~0xF == Self.skippableMagic {
            let length = try reader.integer(4)
            _ = try reader.bytes(length)
            return
        }
        guard magic == Self.magic else { throw GzipError.damaged }
        let hasChecksum = try readFrameHeader(&reader)
        let blocks = ZstdBlockDecoder(output: output)
        let start = output.count
        var isLast = false
        while !isLast {
            let header = try reader.integer(3)
            isLast = header & 1 == 1
            let length = header >> 3
            guard length <= Self.longestBlock else { throw GzipError.damaged }
            switch (header >> 1) & 3 {
            case 0:
                try output.append(reader.bytes(length))
            case 1:
                try output.append(UInt8(reader.integer(1)), count: length)
            case 2:
                try blocks.decode(reader.bytes(length))
            default:
                throw GzipError.damaged
            }
            try onProgress(reader.position)
        }
        if hasChecksum, try reader.integer(4) != output.checksum(from: start) { throw GzipError.damaged }
        try onProgress(reader.position)
    }

    private func readFrameHeader(_ reader: inout ByteReader) throws -> Bool {
        let descriptor = try reader.integer(1)
        let isSingleSegment = descriptor & 0x20 != 0
        if !isSingleSegment { _ = try reader.integer(1) }
        let dictionary = try reader.integer([0, 1, 2, 4][descriptor & 3])
        guard dictionary == 0, descriptor & 8 == 0 else { throw GzipError.damaged }
        _ = try reader.bytes([isSingleSegment ? 1 : 0, 2, 4, 8][descriptor >> 6])
        return descriptor & 4 != 0
    }
}

struct ByteReader {
    private let input: UnsafeRawBufferPointer
    private let emptyError: GzipError
    private(set) var position = 0

    init(_ input: UnsafeRawBufferPointer, whenEmpty emptyError: GzipError = .damaged) {
        self.input = input
        self.emptyError = emptyError
    }

    var rest: UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(rebasing: input[position...])
    }

    mutating func bytes(_ count: Int) throws -> UnsafeRawBufferPointer {
        guard count >= 0, count <= input.count - position else { throw emptyError }
        defer { position += count }
        return UnsafeRawBufferPointer(rebasing: input[position..<position + count])
    }

    mutating func integer(_ count: Int) throws -> Int {
        try bytes(count).reversed().reduce(0) { $0 << 8 | Int($1) }
    }
}

final class OutputBytes {
    private static let firstCapacity = 262_144

    private(set) var count = 0
    private let limit: Int
    private var capacity: Int
    private var start: UnsafeMutablePointer<UInt8>
    private var isTaken = false

    init(limit: Int) {
        self.limit = limit
        capacity = OutputBytes.firstCapacity
        start = OutputBytes.allocate(capacity)
    }

    deinit {
        if !isTaken { free(start) }
    }

    func append(_ bytes: UnsafeRawBufferPointer) throws {
        try reserve(bytes.count)
        guard let source = bytes.baseAddress else { return }
        memcpy(start + count, source, bytes.count)
        count += bytes.count
    }

    func append(_ byte: UInt8, count length: Int) throws {
        try reserve(length)
        memset(start + count, Int32(byte), length)
        count += length
    }

    func repeatBytes(distance: Int, count length: Int, after firstByte: Int) throws {
        guard distance > 0, distance <= count - firstByte else { throw GzipError.damaged }
        try reserve(length)
        let target = start + count
        let source = target - distance
        if distance >= length {
            memcpy(target, source, length)
        } else {
            for index in 0..<length { target[index] = source[index] }
        }
        count += length
    }

    func checksum(from first: Int) -> Int {
        Int(XXHash64.hash(UnsafeRawBufferPointer(start: start + first, count: count - first)) & 0xFFFF_FFFF)
    }

    func takeData() -> Data {
        guard !isTaken else { return Data() }
        isTaken = true
        return Data(bytesNoCopy: start, count: count, deallocator: .free)
    }

    private func reserve(_ length: Int) throws {
        guard length <= limit - count else { throw GzipError.tooLarge(limit: limit) }
        guard count + length > capacity else { return }
        while count + length > capacity { capacity *= 2 }
        let larger = OutputBytes.allocate(capacity)
        memcpy(larger, start, count)
        free(start)
        start = larger
    }

    private static func allocate(_ capacity: Int) -> UnsafeMutablePointer<UInt8> {
        guard let memory = malloc(capacity) else { fatalError("Out of memory") }
        return memory.bindMemory(to: UInt8.self, capacity: capacity)
    }
}
