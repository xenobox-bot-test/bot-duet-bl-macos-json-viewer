import Foundation
import JSONViewerCore

@MainActor
public final class MarkedLines {
    private struct Line: Codable {
        let number: Int
        let digest: UInt64
        var note: String?
    }

    private struct File: Codable {
        let path: String
        let lines: [Line]
    }

    public static let shared = MarkedLines()
    static let fileLimit = 50
    static let lineLimit = 1_000
    private static let key = "markedLines"

    private var files: [File]
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        files = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([File].self, from: $0) } ?? []
    }

    func marks(in entries: [LogEntry], of url: URL) -> (lines: Set<LogEntry.ID>, notes: [LogEntry.ID: String]) {
        let path = url.standardizedFileURL.path
        guard let file = files.first(where: { $0.path == path }) else { return ([], [:]) }
        let kept = file.lines.filter { line in
            LogModel.rowIndex(of: line.number, in: entries).map { Self.digest(of: entries[$0]) } == line.digest
        }
        let notes = kept.reduce(into: [LogEntry.ID: String]()) { notes, line in
            if let note = line.note { notes[line.number] = note }
        }
        return (Set(kept.map(\.number)), notes)
    }

    func save(_ marks: Set<LogEntry.ID>, notes: [LogEntry.ID: String] = [:], in entries: [LogEntry], of url: URL) {
        let path = url.standardizedFileURL.path
        let lines = marks.sorted().prefix(Self.lineLimit).compactMap { number in
            LogModel.rowIndex(of: number, in: entries).map {
                Line(number: number, digest: Self.digest(of: entries[$0]), note: notes[number])
            }
        }
        files.removeAll { $0.path == path }
        if !lines.isEmpty { files.insert(File(path: path, lines: lines), at: 0) }
        files = Array(files.prefix(Self.fileLimit))
        defaults.set(try? JSONEncoder().encode(files), forKey: Self.key)
    }

    private static func digest(of entry: LogEntry) -> UInt64 {
        entry.record.rawText.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }
}
