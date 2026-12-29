import Compression
import Foundation

struct XZDecoder {
    private static let chunkLength = 1_048_576
    private static let ending: [UInt8] = [0x59, 0x5A]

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
        guard let bytes = input.bindMemory(to: UInt8.self).baseAddress else { throw GzipError.cutOff }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else {
            throw GzipError.damaged
        }
        defer { compression_stream_destroy(stream) }
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.chunkLength)
        defer { chunk.deallocate() }
        var position = start
        while true {
            let available = min(input.count - position, Self.chunkLength)
            let isLast = position + available == input.count
            stream.pointee.src_ptr = bytes + position
            stream.pointee.src_size = available
            stream.pointee.dst_ptr = chunk
            stream.pointee.dst_size = Self.chunkLength
            let status = compression_stream_process(stream, isLast ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
            let consumed = available - stream.pointee.src_size
            let produced = Self.chunkLength - stream.pointee.dst_size
            position += consumed
            guard output.count + produced <= limit else { throw GzipError.tooLarge(limit: limit) }
            output.append(chunk, count: produced)
            try onProgress(position)
            if status == COMPRESSION_STATUS_END { return position }
            guard status == COMPRESSION_STATUS_OK else {
                throw input.suffix(2).elementsEqual(Self.ending) ? GzipError.damaged : GzipError.cutOff
            }
            guard consumed > 0 || produced > 0 else { throw GzipError.cutOff }
        }
    }
}
