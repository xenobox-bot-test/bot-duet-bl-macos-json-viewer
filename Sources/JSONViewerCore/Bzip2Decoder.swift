import CBzip2
import Foundation

struct Bzip2Decoder {
    private static let chunkLength = 1_048_576

    let limit: Int

    func decode(_ data: Data, signature: [UInt8], onProgress: (Int) throws -> Void) throws -> Data {
        try data.withUnsafeBytes { input in
            var output = Data()
            var position = 0
            repeat {
                position = try decodeStream(input, from: position, into: &output, onProgress: onProgress)
            } while input[position...].starts(with: signature)
            return output
        }
    }

    private func decodeStream(
        _ input: UnsafeRawBufferPointer,
        from start: Int,
        into output: inout Data,
        onProgress: (Int) throws -> Void
    ) throws -> Int {
        guard let bytes = input.bindMemory(to: CChar.self).baseAddress else { throw GzipError.cutOff }
        let stream = UnsafeMutablePointer<bz_stream>.allocate(capacity: 1)
        stream.initialize(to: bz_stream())
        defer {
            stream.deinitialize(count: 1)
            stream.deallocate()
        }
        guard BZ2_bzDecompressInit(stream, 0, 0) == BZ_OK else { throw GzipError.damaged }
        defer { _ = BZ2_bzDecompressEnd(stream) }
        var chunk = [CChar](repeating: 0, count: Self.chunkLength)
        var position = start
        while true {
            let available = min(input.count - position, Self.chunkLength)
            stream.pointee.next_in = UnsafeMutablePointer(mutating: bytes + position)
            stream.pointee.avail_in = UInt32(available)
            let (status, produced) = chunk.withUnsafeMutableBufferPointer { buffer in
                stream.pointee.next_out = buffer.baseAddress
                stream.pointee.avail_out = UInt32(buffer.count)
                let status = BZ2_bzDecompress(stream)
                return (status, buffer.count - Int(stream.pointee.avail_out))
            }
            position += available - Int(stream.pointee.avail_in)
            guard output.count + produced <= limit else { throw GzipError.tooLarge(limit: limit) }
            chunk.withUnsafeBytes { output.append(contentsOf: $0[..<produced]) }
            try onProgress(position)
            if status == BZ_STREAM_END { return position }
            guard status == BZ_OK else { throw GzipError.damaged }
            guard available > 0 || produced > 0 else { throw GzipError.cutOff }
        }
    }
}
