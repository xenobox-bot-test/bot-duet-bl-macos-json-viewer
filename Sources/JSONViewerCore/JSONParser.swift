import Foundation

public typealias ParseProgressHandler = @Sendable (_ bytesRead: Int) throws -> Void

public struct JSONParser: Sendable {
    public static let defaultMaximumDepth = 256

    public let maximumDepth: Int

    public init(maximumDepth: Int = JSONParser.defaultMaximumDepth) {
        self.maximumDepth = maximumDepth
    }

    public func parse(_ text: String) throws -> JSONValue {
        var text = text
        return try text.withUTF8 { try parse(bytes: $0) }
    }

    public func parse(_ data: Data, onProgress: ParseProgressHandler? = nil) throws -> JSONValue {
        try data.withUnsafeBytes { try parse(bytes: $0.bindMemory(to: UInt8.self), onProgress: onProgress) }
    }

    public func parseWithComments(_ data: Data) throws -> JSONValue? {
        try data.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            var reader = JSONReader(bytes: bytes, maximumDepth: maximumDepth, allowsComments: true)
            do {
                let value = try reader.readDocument()
                return reader.commentCount > 0 ? value : nil
            } catch {
                guard reader.commentCount > 0 else { return nil }
                throw error
            }
        }
    }

    public func parse(
        bytes: UnsafeBufferPointer<UInt8>,
        onProgress: ParseProgressHandler? = nil
    ) throws -> JSONValue {
        var reader = JSONReader(bytes: bytes, maximumDepth: maximumDepth, onProgress: onProgress)
        return try reader.readDocument()
    }
}
