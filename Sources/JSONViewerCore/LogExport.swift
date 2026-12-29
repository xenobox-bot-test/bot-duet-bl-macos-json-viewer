import Foundation

public struct LogExport: Sendable {
    private let entries: [LogEntry]

    public init(entries: [LogEntry]) {
        self.entries = entries
    }

    public var data: Data {
        var data = Data()
        data.reserveCapacity(entries.reduce(0) { $0 + $1.record.rawText.utf8.count + 1 })
        for entry in entries {
            data.append(contentsOf: entry.record.rawText.utf8)
            data.append(Byte.lineFeed)
        }
        return data
    }

    public var text: String {
        entries.map(\.record.rawText).joined(separator: "\n")
    }

    public static func fileName(for source: String?) -> String {
        guard let source else { return "log-filtered.log" }
        var parts = CompressedFormat.contentName(for: source).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        while parts.count > 2, let last = parts.last, !last.isEmpty, last.allSatisfy(\.isNumber) { parts.removeLast() }
        let fileExtension = parts.count > 1 && parts.last?.isEmpty == false ? parts.removeLast() : "log"
        return "\(parts.joined(separator: "."))-filtered.\(fileExtension)"
    }
}
