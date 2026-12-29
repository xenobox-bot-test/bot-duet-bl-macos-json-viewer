import Foundation
import JSONViewerCore
import Observation

struct LoadedFile: Sendable {
    private static let chunkLength = 4 * 1_048_576
    private static let readingShare = 0.2
    private static let unpackingShare = 0.2
    private static let finishedShare = 0.95

    let name: String
    let isCompressed: Bool
    let isExactText: Bool
    let stamp: FileStamp?
    let format: ViewerDocument.Format
    let text: String
    let content: ParsedContent

    init(url: URL, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) throws {
        let stamp = FileStamp(url)
        let stored = try LoadedFile.read(url) { onProgress($0 * LoadedFile.readingShare) }
        try self.init(stored: stored, name: url.lastPathComponent, stamp: stamp, onProgress: onProgress)
    }

    init(
        stored: Data,
        name: String,
        stamp: FileStamp? = nil,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) throws {
        self.name = name
        self.stamp = stamp
        let compressedFormat = CompressedFormat(stored)
        isCompressed = compressedFormat != nil
        let unpacked = try compressedFormat.map { try LoadedFile.unpack(stored, as: $0, onProgress: onProgress) } ?? stored
        format = ViewerDocument.Format(fileName: isCompressed ? CompressedFormat.contentName(for: name) : name)
        let isBinaryList = format == .propertyList && PropertyListReader.isBinary(unpacked)
        let data = try isBinaryList ? PropertyListReader.xml(from: unpacked) : unpacked
        text = String(decoding: data, as: UTF8.self)
        isExactText = !isBinaryList && LoadedFile.isEqual(text, data)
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

    private static func isEqual(_ text: String, _ data: Data) -> Bool {
        guard text.utf8.count == data.count else { return false }
        return data.withUnsafeBytes { bytes in
            text.utf8.withContiguousStorageIfAvailable { characters in
                guard let first = bytes.baseAddress, let second = characters.baseAddress else { return true }
                return memcmp(first, second, bytes.count) == 0
            }
        } ?? data.elementsEqual(text.utf8)
    }

    private static func unpack(_ data: Data, as format: CompressedFormat, onProgress: (Double) -> Void) throws -> Data {
        try format.decode(data) { bytesRead in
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

    @ObservationIgnored let url: URL
    @ObservationIgnored private let request: WebRequest
    @ObservationIgnored private var isCancelled = false
    @ObservationIgnored private var task: Task<LoadedFile, Error>?

    init(url: URL, request: WebRequest? = nil) {
        self.url = url
        self.request = request ?? WebRequest(url: url)
        name = url.isFileURL ? url.lastPathComponent : url.host() ?? url.absoluteString
    }

    func cancel() {
        isCancelled = true
        task?.cancel()
    }

    func file() async throws -> LoadedFile {
        let (url, request) = (url, request)
        let (progress, continuation) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let task = Task.detached(priority: .userInitiated) {
            defer { continuation.finish() }
            guard !url.isFileURL else { return try LoadedFile(url: url) { continuation.yield($0) } }
            let document = try await WebDocument.load(request)
            return try LoadedFile(stored: document.data, name: document.name) { continuation.yield($0) }
        }
        self.task = task
        if isCancelled { task.cancel() }
        for await fraction in progress {
            self.fraction = fraction
        }
        return try await task.value
    }
}
