import Foundation

public struct LogNotes: Sendable {
    public struct Line: Equatable, Sendable {
        public let number: LogEntry.ID
        public let time: String?
        public let level: LogLevel?
        public let message: String
        public let note: String
    }

    public let name: String
    public let lines: [Line]

    public init(of entries: [LogEntry], notes: [LogEntry.ID: String], named name: String) {
        self.name = name
        lines = entries.map { entry in
            Line(
                number: entry.id,
                time: entry.timestamp.flatMap { entry.message.contains($0) ? nil : $0 },
                level: entry.isContinuation ? nil : entry.level,
                message: LogSummary.short(entry.message),
                note: LogNotes.oneLine(notes[entry.id] ?? "")
            )
        }
    }

    public var markdown: String {
        var text = "**\(name)**\n\n"
        for line in lines {
            let start = [line.time, line.level?.rawValue.uppercased()].compactMap { $0 }.map { "\($0) " }.joined()
            text += "- \(start)`\(line.message)` (\(localized("line \(line.number)")))"
            text += line.note.isEmpty ? "\n" : "\n  \(line.note)\n"
        }
        return text
    }

    private static func oneLine(_ note: String) -> String {
        note.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}
