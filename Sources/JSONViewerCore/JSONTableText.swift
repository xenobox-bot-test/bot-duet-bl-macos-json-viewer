extension JSONTable {
    public enum TextFormat: String, CaseIterable, Identifiable, Sendable {
        case csv = "CSV"
        case markdown = "Markdown"
        case json = "JSON"

        public var id: String {
            rawValue
        }
    }

    public func text(rows: [Int], columns: [Column]? = nil, as format: TextFormat) -> String {
        let columns = columns ?? self.columns
        switch format {
        case .csv:
            return csv(rows: rows, columns: columns)
        case .markdown:
            return markdown(rows: rows, columns: columns)
        case .json:
            return JSONFormatter().string(from: .array(rows.map { elements[$0] }))
        }
    }

    private func markdown(rows: [Int], columns: [Column]) -> String {
        let formatter = JSONFormatter(style: .compact)
        let header = columns.map { JSONTable.markdownCell($0.name) }
        var lines = [header, columns.map { _ in "---" }]
        for row in rows {
            lines.append(columns.map { column in
                guard let value = self.value(row: row, column: column), value != .null else { return "" }
                return JSONTable.markdownCell(value.scalarText ?? formatter.string(from: value))
            })
        }
        return lines.map { "| \($0.joined(separator: " | ")) |\n" }.joined()
    }

    private static func markdownCell(_ text: String) -> String {
        text.replacing("|", with: "\\|")
            .replacing("\r\n", with: "<br>")
            .replacing("\n", with: "<br>")
    }
}
