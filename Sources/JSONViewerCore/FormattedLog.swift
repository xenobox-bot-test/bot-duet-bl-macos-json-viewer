public struct FormattedLog: Sendable {
    public struct Edit: Hashable, Sendable {
        public let keptLength: Int
        public let text: String
    }

    public let formatter: JSONFormatter
    private var length = 0
    private var lastRecordStart = 0
    private var lastLine = 0

    public init(formatter: JSONFormatter) {
        self.formatter = formatter
    }

    public mutating func replaceRecords(
        from firstLine: Int,
        with records: some Sequence<LogRecord>
    ) -> Edit {
        if firstLine <= 1 {
            length = 0
        } else if lastLine >= firstLine {
            length = lastRecordStart
        }
        lastLine = firstLine - 1
        let keptLength = length
        var output = ""
        for record in records {
            lastRecordStart = keptLength + output.utf8.count
            lastLine = record.lineNumber
            if lastRecordStart > 0 { output += "\n" }
            output += record.formatted(with: formatter)
        }
        length = keptLength + output.utf8.count
        return Edit(keptLength: keptLength, text: output)
    }
}

extension LogRecord {
    func formatted(with formatter: JSONFormatter) -> String {
        guard let value else { return formatter.style == .yaml ? "# \(rawText)" : rawText }
        let text = formatter.string(from: value)
        return formatter.style == .yaml ? "---\n" + text.dropLast() : text
    }
}
