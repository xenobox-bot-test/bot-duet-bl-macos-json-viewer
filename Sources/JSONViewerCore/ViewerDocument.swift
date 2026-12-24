import Foundation

public enum ViewerDocument: Hashable, Sendable {
    public enum Format: Hashable, Sendable {
        case automatic
        case json
        case lines

        public init(fileExtension: String) {
            switch fileExtension.lowercased() {
            case "ndjson", "jsonl", "log":
                self = .lines
            default:
                self = .automatic
            }
        }
    }

    case json(JSONValue)
    case lines([LogRecord])

    public init(data: Data, format: Format = .automatic, parser: JSONParser = JSONParser()) throws {
        switch format {
        case .json:
            self = .json(try parser.parse(data))
        case .lines:
            self = .lines(NDJSONParser(parser: parser).parse(data))
        case .automatic:
            do {
                self = .json(try parser.parse(data))
            } catch {
                let records = NDJSONParser(parser: parser).parse(data)
                guard ViewerDocument.looksLikeLines(records) else { throw error }
                self = .lines(records)
            }
        }
    }

    private static func looksLikeLines(_ records: [LogRecord]) -> Bool {
        let containers = records.filter { $0.value?.isContainer == true }.count
        return containers >= 2 && containers * 2 > records.count
    }
}

extension ViewerDocument {
    public func formatted(with formatter: JSONFormatter) -> String {
        switch self {
        case .json(let value):
            return formatter.string(from: value)
        case .lines(let records):
            return records
                .map { record in record.value.map(formatter.string(from:)) ?? record.rawText }
                .joined(separator: "\n")
        }
    }
}
