public struct LogField: Hashable, Sendable, Identifiable {
    public static let sampleSize = 500
    static let maximumDepth = 4
    static let listedItems = 20

    public let path: [String]

    public init(path: [String]) {
        self.path = path
    }

    public var id: [String] {
        path
    }

    public var name: String {
        path.joined(separator: ".")
    }

    public func text(in entry: LogEntry) -> String? {
        var value = entry.record.value
        for key in path { value = value?[key] }
        guard let value else { return nil }
        if let text = value.scalarText { return text }
        guard case .array(let elements) = value else { return LogField.count(value.childCount, "field") }
        let texts = elements.prefix(LogField.listedItems + 1).compactMap(\.scalarText)
        return texts.count == elements.count ? texts.joined(separator: ", ") : LogField.count(elements.count, "item")
    }

    private static func count(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    public static func fields(in entries: [LogEntry], limit: Int = 60) -> [LogField] {
        let step = max(1, entries.count / sampleSize)
        var fields: [LogField] = []
        var known: Set<[String]> = []
        for index in stride(from: 0, to: entries.count, by: step) {
            for field in LogField.fields(of: entries[index]) where known.insert(field.path).inserted {
                fields.append(field)
                if fields.count == limit { return fields }
            }
        }
        return fields
    }

    public static func fields(of entry: LogEntry) -> [LogField] {
        guard let value = entry.record.value else { return [] }
        var fields: [LogField] = []
        collect(value, at: [], skipping: LogEntry.shownKeys(in: value), into: &fields)
        return fields
    }

    private static func collect(
        _ value: JSONValue,
        at path: [String],
        skipping skipped: Set<String>,
        into fields: inout [LogField]
    ) {
        guard case .object(let members) = value else { return }
        for member in members where !skipped.contains(member.key) {
            let memberPath = path + [member.key]
            if case .object = member.value, memberPath.count < maximumDepth {
                collect(member.value, at: memberPath, skipping: [], into: &fields)
            } else {
                fields.append(LogField(path: memberPath))
            }
        }
    }
}
