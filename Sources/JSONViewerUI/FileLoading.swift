import Foundation
import JSONViewerCore
import Observation

struct LoadedFile: Sendable {
    private static let chunkLength = 4 * 1_048_576
    private static let readingShare = 0.2
    private static let unpackingShare = 0.2
    private static let finishedShare = 0.95

    let isCompressed: Bool
    let format: ViewerDocument.Format
    let text: String
    let content: ParsedContent

    init(url: URL, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) throws {
        let stored = try LoadedFile.read(url) { onProgress($0 * LoadedFile.readingShare) }
        isCompressed = GzipDecoder.canDecode(stored)
        let data = try isCompressed ? LoadedFile.unpack(stored, onProgress: onProgress) : stored
        let name = url.lastPathComponent
        format = ViewerDocument.Format(fileName: isCompressed ? GzipDecoder.contentName(for: name) : name)
        text = String(decoding: data, as: UTF8.self)
        try Task.checkCancellation()
        let length = Double(max(data.count, 1))
        let start = LoadedFile.readingShare + (isCompressed ? LoadedFile.unpackingShare : 0)
        content = ParsedContent(data: data, format: format) { bytesRead in
            try Task.checkCancellation()
            onProgress(start + (LoadedFile.finishedShare - start) * Double(bytesRead) / length)
        }
        try Task.checkCancellation()
        onProgress(1)
    }

    private static func unpack(_ data: Data, onProgress: (Double) -> Void) throws -> Data {
        try GzipDecoder().decode(data) { bytesRead in
            try Task.checkCancellation()
            onProgress(readingShare + unpackingShare * Double(bytesRead) / Double(data.count))
        }
    }

    private static func read(_ url: URL, onProgress: (Double) -> Void) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        var data = Data()
        data.reserveCapacity(size)
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: chunkLength) }), !chunk.isEmpty {
            try Task.checkCancellation()
            data.append(chunk)
            onProgress(min(Double(data.count) / Double(max(size, 1)), 1))
        }
        return data
    }
}

@MainActor
@Observable
public final class FileLoading {
    public let name: String
    public internal(set) var fraction = 0.0

    @ObservationIgnored private let url: URL
    @ObservationIgnored private var isCancelled = false
    @ObservationIgnored private var task: Task<LoadedFile, Error>?

    init(url: URL) {
        self.url = url
        name = url.lastPathComponent
    }

    func cancel() {
        isCancelled = true
        task?.cancel()
    }

    func file() async throws -> LoadedFile {
        let url = url
        let (progress, continuation) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let task = Task.detached(priority: .userInitiated) {
            defer { continuation.finish() }
            return try LoadedFile(url: url) { continuation.yield($0) }
        }
        self.task = task
        if isCancelled { task.cancel() }
        for await fraction in progress {
            self.fraction = fraction
        }
        return try await task.value
    }
}
