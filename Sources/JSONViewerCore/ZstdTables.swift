import Foundation

struct BackwardBits {
    private let bytes: UnsafeRawBufferPointer
    private(set) var position: Int

    init(_ bytes: UnsafeRawBufferPointer) throws {
        guard let last = bytes.last, last != 0 else { throw GzipError.damaged }
        self.bytes = bytes
        position = bytes.count * 8 - last.leadingZeroBitCount - 1
    }

    mutating func read(_ count: Int) -> Int {
        defer { position -= count }
        return peek(count)
    }

    mutating func skip(_ count: Int) {
        position -= count
    }

    func peek(_ count: Int) -> Int {
        let start = position - count
        guard start >= 0 else {
            return position > 0 ? bits(at: 0, count: position) << -start : 0
        }
        return bits(at: start, count: count)
    }

    private func bits(at start: Int, count: Int) -> Int {
        let first = start >> 3
        var word: UInt64 = 0
        if first + 8 <= bytes.count {
            word = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: first, as: UInt64.self))
        } else {
            for index in first..<max(first, bytes.count) { word |= UInt64(bytes[index]) << UInt64((index - first) * 8) }
        }
        return Int((word >> UInt64(start & 7)) & (1 << UInt64(count) - 1))
    }
}

struct FiniteStateTable {
    struct Entry {
        let symbol: UInt8
        let bits: UInt8
        let base: UInt16
    }

    let accuracy: Int
    let entries: [Entry]

    init(symbol: UInt8) {
        accuracy = 0
        entries = [Entry(symbol: symbol, bits: 0, base: 0)]
    }

    init(frequencies: [Int], accuracy: Int) {
        let size = 1 << accuracy
        var symbols = [Int](repeating: 0, count: size)
        var states = frequencies.map(abs)
        var high = size
        for (symbol, frequency) in frequencies.enumerated() where frequency < 0 {
            high -= 1
            symbols[high] = symbol
        }
        let step = size >> 1 + size >> 3 + 3
        var position = 0
        for (symbol, frequency) in frequencies.enumerated() where frequency > 0 {
            for _ in 0..<frequency {
                symbols[position] = symbol
                repeat { position = (position + step) & (size - 1) } while position >= high
            }
        }
        self.accuracy = accuracy
        entries = symbols.map { symbol in
            let state = states[symbol]
            states[symbol] += 1
            let bits = accuracy - highestBit(of: state)
            return Entry(symbol: UInt8(symbol), bits: UInt8(bits), base: UInt16(state << bits - size))
        }
    }

    init(_ reader: inout ByteReader, largestSymbol: Int, largestAccuracy: Int) throws {
        let bytes = reader.rest
        var position = 0
        func read(_ count: Int) -> Int {
            var value = 0
            for bit in 0..<count where (position + bit) >> 3 < bytes.count {
                value |= Int(bytes[(position + bit) >> 3] >> UInt8((position + bit) & 7) & 1) << bit
            }
            position += count
            return value
        }
        let accuracy = read(4) + 5
        guard accuracy <= largestAccuracy else { throw GzipError.damaged }
        var remaining = 1 << accuracy
        var frequencies: [Int] = []
        while remaining > 0 {
            guard frequencies.count <= largestSymbol else { throw GzipError.damaged }
            let count = highestBit(of: remaining + 1) + 1
            var value = read(count)
            let lowMask = 1 << (count - 1) - 1
            let threshold = 1 << count - 1 - (remaining + 1)
            if value & lowMask < threshold {
                position -= 1
                value &= lowMask
            } else if value > lowMask {
                value -= threshold
            }
            let frequency = value - 1
            remaining -= abs(frequency)
            frequencies.append(frequency)
            var zeros = frequency == 0 ? 3 : 0
            while zeros == 3 {
                zeros = read(2)
                frequencies.append(contentsOf: repeatElement(0, count: zeros))
            }
        }
        guard remaining == 0, frequencies.count <= largestSymbol + 1 else { throw GzipError.damaged }
        _ = try reader.bytes((position + 7) / 8)
        self.init(frequencies: frequencies, accuracy: accuracy)
    }
}

struct HuffmanTable {
    private struct Entry {
        let symbol: UInt8
        let bits: UInt8
    }

    private static let longestCode = 11
    private static let largestWeightCount = 255

    private let longestBits: Int
    private let entries: [Entry]

    init(_ reader: inout ByteReader) throws {
        var weights = try HuffmanTable.readWeights(&reader)
        guard weights.allSatisfy({ $0 <= HuffmanTable.longestCode }) else { throw GzipError.damaged }
        let sum = weights.reduce(0) { $0 + ($1 > 0 ? 1 << ($1 - 1) : 0) }
        guard sum > 0 else { throw GzipError.damaged }
        let longestBits = highestBit(of: sum) + 1
        let left = 1 << longestBits - sum
        guard longestBits <= HuffmanTable.longestCode, left & (left - 1) == 0 else { throw GzipError.damaged }
        weights.append(highestBit(of: left) + 1)
        var entries: [Entry] = []
        entries.reserveCapacity(1 << longestBits)
        for weight in 1...longestBits {
            for (symbol, symbolWeight) in weights.enumerated() where symbolWeight == weight {
                let entry = Entry(symbol: UInt8(symbol), bits: UInt8(longestBits + 1 - weight))
                entries.append(contentsOf: repeatElement(entry, count: 1 << (weight - 1)))
            }
        }
        guard entries.count == 1 << longestBits else { throw GzipError.damaged }
        self.longestBits = longestBits
        self.entries = entries
    }

    func decode(_ bytes: UnsafeRawBufferPointer, count: Int, to target: UnsafeMutablePointer<UInt8>) throws {
        var bits = try BackwardBits(bytes)
        entries.withUnsafeBufferPointer { entries in
            for index in 0..<count {
                let entry = entries[bits.peek(longestBits)]
                target[index] = entry.symbol
                bits.skip(Int(entry.bits))
            }
        }
        guard bits.position == 0 else { throw GzipError.damaged }
    }

    private static func readWeights(_ reader: inout ByteReader) throws -> [Int] {
        let header = try reader.integer(1)
        guard header < 128 else {
            let count = header - 127
            let bytes = try reader.bytes((count + 1) / 2)
            return (0..<count).map { Int($0 & 1 == 0 ? bytes[$0 / 2] >> 4 : bytes[$0 / 2] & 15) }
        }
        var content = ByteReader(try reader.bytes(header))
        let table = try FiniteStateTable(&content, largestSymbol: largestWeightCount, largestAccuracy: 6)
        var bits = try BackwardBits(content.rest)
        var state = bits.read(table.accuracy)
        var nextState = bits.read(table.accuracy)
        var weights: [Int] = []
        while weights.count < largestWeightCount {
            let entry = table.entries[state]
            weights.append(Int(entry.symbol))
            guard bits.position >= Int(entry.bits) else {
                weights.append(Int(table.entries[nextState].symbol))
                guard weights.count <= largestWeightCount else { break }
                return weights
            }
            (state, nextState) = (nextState, Int(entry.base) + bits.read(Int(entry.bits)))
        }
        throw GzipError.damaged
    }
}

private func highestBit(of number: Int) -> Int {
    Int.bitWidth - 1 - number.leadingZeroBitCount
}
