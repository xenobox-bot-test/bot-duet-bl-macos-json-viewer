import Foundation

public struct LogUpdate: Hashable, Sendable {
    public let firstLine: Int
    public let records: [LogRecord]
    public let keptTextLength: Int
    public let text: String
    public let entries: [LogEntry]?

    public var restartsFile: Bool {
        firstLine == 1
    }
}

public protocol LogFollowing: Sendable {
    mutating func readChanges() throws -> LogUpdate?
}

public struct LogFollower: LogFollowing {
    private struct FileState: Hashable, Sendable {
        let identifier: UInt64
        let size: UInt64
        let modified: Date

        init(url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            identifier = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
            size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            modified = attributes[.modificationDate] as? Date ?? .distantPast
        }
    }

    public let url: URL
    private let parser: NDJSONParser
    private var state: FileState?
    private var completeBytes: UInt64 = 0
    private var completeTextLength = 0
    private var nextLine = 1

    public init(url: URL, parser: NDJSONParser = NDJSONParser()) {
        self.url = url
        self.parser = parser
    }

    public mutating func readChanges() throws -> LogUpdate? {
        let current = try FileState(url: url)
        guard current != state else { return nil }
        if let state, current.identifier != state.identifier || current.size <= state.size {
            completeBytes = 0
            completeTextLength = 0
            nextLine = 1
        }
        let data = try readData(from: completeBytes)
        state = current
        let update = LogUpdate(
            firstLine: nextLine,
            records: parser.parse(data, firstLine: nextLine, baseOffset: Int(completeBytes)),
            keptTextLength: completeTextLength,
            text: String(decoding: data, as: UTF8.self),
            entries: nil
        )
        advance(past: data)
        return update
    }

    private func readData(from offset: UInt64) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        return try handle.readToEnd() ?? Data()
    }

    private mutating func advance(past data: Data) {
        guard let lastBreak = data.lastIndex(of: Byte.lineFeed) else { return }
        let complete = data[data.startIndex...lastBreak]
        completeBytes += UInt64(complete.count)
        completeTextLength += String(decoding: complete, as: UTF8.self).utf8.count
        nextLine += complete.reduce(0) { $0 + ($1 == Byte.lineFeed ? 1 : 0) }
    }
}
