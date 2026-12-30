import Foundation

final class ZstdBlockDecoder {
    private struct Length {
        let base: Int
        let bits: Int
    }

    private static let longestLiterals = 131_072
    private static let literalLengths = lengths(
        from: 0,
        bits: Array(repeating: 0, count: 16) + [1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]
    )
    private static let matchLengths = lengths(
        from: 3,
        bits: Array(repeating: 0, count: 32) + [1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]
    )
    private static let literalLengthTable = FiniteStateTable(
        frequencies: [
            4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2,
            2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1
        ],
        accuracy: 6
    )
    private static let matchLengthTable = FiniteStateTable(
        frequencies: [
            1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
            1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1
        ],
        accuracy: 6
    )
    private static let offsetTable = FiniteStateTable(
        frequencies: [1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1],
        accuracy: 5
    )

    private let output: OutputBytes
    private let firstByte: Int
    private let literals = UnsafeMutablePointer<UInt8>.allocate(capacity: ZstdBlockDecoder.longestLiterals)
    private var huffmanTable: HuffmanTable?
    private var literalLengthTable: FiniteStateTable?
    private var matchLengthTable: FiniteStateTable?
    private var offsetTable: FiniteStateTable?
    private var recentOffsets = (1, 4, 8)

    init(output: OutputBytes) {
        self.output = output
        firstByte = output.count
    }

    deinit {
        literals.deallocate()
    }

    func decode(_ block: UnsafeRawBufferPointer) throws {
        var reader = ByteReader(block)
        let literalCount = try readLiterals(&reader)
        let sequenceCount = try readSequenceCount(&reader)
        let used = sequenceCount == 0 ? 0 : try copySequences(sequenceCount, from: &reader, literalCount: literalCount)
        try output.append(UnsafeRawBufferPointer(start: literals + used, count: literalCount - used))
    }

    private func readLiterals(_ reader: inout ByteReader) throws -> Int {
        let header = Int(reader.rest.first ?? 0)
        let kind = header & 3
        let size = (header >> 2) & 3
        guard kind > 1 else {
            let count = try size & 1 == 0 ? reader.integer(1) >> 3 : reader.integer(size == 1 ? 2 : 3) >> 4
            guard count <= Self.longestLiterals else { throw GzipError.damaged }
            if kind == 1 {
                memset(literals, Int32(try reader.integer(1)), count)
            } else if let source = try reader.bytes(count).baseAddress {
                memcpy(literals, source, count)
            }
            return count
        }
        let bits = [10, 10, 14, 18][size]
        let sizes = try reader.integer([3, 3, 4, 5][size]) >> 4
        let count = sizes & (1 << bits - 1)
        guard count <= Self.longestLiterals else { throw GzipError.damaged }
        var content = ByteReader(try reader.bytes(sizes >> bits))
        if kind == 2 { huffmanTable = try HuffmanTable(&content) }
        guard let huffmanTable else { throw GzipError.damaged }
        guard size > 0 else {
            try huffmanTable.decode(content.rest, count: count, to: literals)
            return count
        }
        let lengths = try (0..<3).map { _ in try content.integer(2) }
        let part = (count + 3) / 4
        guard part * 3 <= count else { throw GzipError.damaged }
        for (index, length) in lengths.enumerated() {
            try huffmanTable.decode(content.bytes(length), count: part, to: literals + part * index)
        }
        try huffmanTable.decode(content.rest, count: count - part * 3, to: literals + part * 3)
        return count
    }

    private func readSequenceCount(_ reader: inout ByteReader) throws -> Int {
        let first = try reader.integer(1)
        if first < 128 { return first }
        return try first < 255 ? (first - 128) << 8 + reader.integer(1) : reader.integer(2) + 0x7F00
    }

    private func copySequences(_ count: Int, from reader: inout ByteReader, literalCount: Int) throws -> Int {
        let modes = try reader.integer(1)
        let lengthTable = try table(
            modes >> 6, &reader, usual: Self.literalLengthTable, last: literalLengthTable, largestSymbol: 35, largestAccuracy: 9
        )
        literalLengthTable = lengthTable
        let distanceTable = try table(
            modes >> 4 & 3, &reader, usual: Self.offsetTable, last: offsetTable, largestSymbol: 31, largestAccuracy: 8
        )
        offsetTable = distanceTable
        let repeatTable = try table(
            modes >> 2 & 3, &reader, usual: Self.matchLengthTable, last: matchLengthTable, largestSymbol: 52, largestAccuracy: 9
        )
        matchLengthTable = repeatTable
        var bits = try BackwardBits(reader.rest)
        var lengthState = bits.read(lengthTable.accuracy)
        var distanceState = bits.read(distanceTable.accuracy)
        var repeatState = bits.read(repeatTable.accuracy)
        var used = 0
        for index in 1...count {
            let length = lengthTable.entries[lengthState]
            let distance = distanceTable.entries[distanceState]
            let repeated = repeatTable.entries[repeatState]
            let offsetValue = 1 << Int(distance.symbol) + bits.read(Int(distance.symbol))
            let match = Self.matchLengths[Int(repeated.symbol)]
            let matchLength = match.base + bits.read(match.bits)
            let literal = Self.literalLengths[Int(length.symbol)]
            let literalLength = literal.base + bits.read(literal.bits)
            guard literalLength <= literalCount - used else { throw GzipError.damaged }
            try output.append(UnsafeRawBufferPointer(start: literals + used, count: literalLength))
            used += literalLength
            let offset = self.offset(of: offsetValue, hasLiterals: literalLength > 0)
            try output.repeatBytes(distance: offset, count: matchLength, after: firstByte)
            guard index < count else { break }
            lengthState = Int(length.base) + bits.read(Int(length.bits))
            repeatState = Int(repeated.base) + bits.read(Int(repeated.bits))
            distanceState = Int(distance.base) + bits.read(Int(distance.bits))
        }
        guard bits.position == 0 else { throw GzipError.damaged }
        return used
    }

    private func table(
        _ mode: Int,
        _ reader: inout ByteReader,
        usual: FiniteStateTable,
        last: FiniteStateTable?,
        largestSymbol: Int,
        largestAccuracy: Int
    ) throws -> FiniteStateTable {
        switch mode {
        case 0:
            return usual
        case 1:
            let symbol = try reader.integer(1)
            guard symbol <= largestSymbol else { throw GzipError.damaged }
            return FiniteStateTable(symbol: UInt8(symbol))
        case 2:
            return try FiniteStateTable(&reader, largestSymbol: largestSymbol, largestAccuracy: largestAccuracy)
        default:
            guard let last else { throw GzipError.damaged }
            return last
        }
    }

    private func offset(of value: Int, hasLiterals: Bool) -> Int {
        let (first, second, third) = recentOffsets
        switch hasLiterals ? value : value + (value > 3 ? 0 : 1) {
        case 1:
            return first
        case 2:
            recentOffsets = (second, first, third)
        case 3:
            recentOffsets = (third, first, second)
        case 4 where value == 3:
            recentOffsets = (first - 1, first, second)
        default:
            recentOffsets = (value - 3, first, second)
        }
        return recentOffsets.0
    }

    private static func lengths(from first: Int, bits: [Int]) -> [Length] {
        var base = first
        return bits.map { bits in
            defer { base += 1 << bits }
            return Length(base: base, bits: bits)
        }
    }
}
