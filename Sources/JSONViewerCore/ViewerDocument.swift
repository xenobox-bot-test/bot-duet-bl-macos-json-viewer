import Foundation

public enum ViewerDocument: Hashable, Sendable {
    public enum Format: Hashable, Sendable {
        case automatic
        case json
        case lines
        case text
        case csv
        case yaml
        case toml
        case propertyList
        case settings
        case xml

        private static let lockFiles: Set<String> = ["cargo.lock", "poetry.lock", "uv.lock", "pdm.lock"]

        public var isConverted: Bool {
            switch self {
            case .csv, .yaml, .toml, .propertyList, .settings, .xml:
                return true
            case .automatic, .json, .lines, .text:
                return false
            }
        }

        public init(fileExtension: String) {
            switch fileExtension.lowercased() {
            case "ndjson", "jsonl", "log", "out", "err":
                self = .lines
            case "", "txt", "text":
                self = .text
            case "csv", "tsv", "tab":
                self = .csv
            case "yaml", "yml":
                self = .yaml
            case "toml":
                self = .toml
            case "plist", "entitlements", "xcprivacy", "strings", "stringsdict":
                self = .propertyList
            case "ini", "cfg", "properties", "env", "editorconfig", "gitconfig", "npmrc":
                self = .settings
            case "xml", "xsd", "wsdl", "pom", "csproj", "vcxproj", "nuspec", "resx", "storyboard", "xib", "xcscheme", "rss", "atom", "gpx", "kml":
                self = .xml
            default:
                self = .automatic
            }
        }

        public init(fileName: String) {
            guard !Format.lockFiles.contains(fileName.lowercased()) else {
                self = .toml
                return
            }
            guard !fileName.lowercased().hasPrefix(".env.") else {
                self = .settings
                return
            }
            let parts = fileName.lowercased().split(separator: ".", omittingEmptySubsequences: false)
            let fileExtension = parts.count > 1 ? String(parts[parts.count - 1]) : ""
            let isRotatedLog = parts.dropFirst().dropLast().contains("log")
            let isCompressed = ["gz", "bz2", "xz", "zst", "zip"].contains(fileExtension)
            self = isRotatedLog && !isCompressed ? .lines : Format(fileExtension: fileExtension)
        }
    }

    case json(JSONValue)
    case commentedJSON(JSONValue)
    case lines([LogRecord])

    public init(
        data: Data,
        format: Format = .automatic,
        parser: JSONParser = JSONParser(),
        onProgress: @escaping ParseProgressHandler = { _ in }
    ) throws {
        switch format {
        case .json:
            do {
                self = .json(try parser.parse(data, onProgress: onProgress))
            } catch let error as JSONParseError {
                guard ViewerDocument.mayHaveComments(data, error: error),
                      let value = try parser.parseWithComments(data) else { throw error }
                self = .commentedJSON(value)
            }
        case .lines:
            self = .lines(try NDJSONParser(parser: parser).parse(data, onProgress: onProgress))
        case .csv:
            self = .json(try CSVParser().parse(data, onProgress: onProgress))
        case .yaml:
            self = .json(try YAMLParser().parse(data, onProgress: onProgress))
        case .toml:
            self = .json(try TOMLParser().parse(data, onProgress: onProgress))
        case .propertyList:
            self = .json(try PropertyListReader().parse(data))
        case .settings:
            self = .json(SettingsParser().parse(data))
        case .xml:
            self = .json(try XMLReader().parse(data, onProgress: onProgress))
        case .automatic, .text:
            do {
                self = .json(try parser.parse(data, onProgress: onProgress))
            } catch let strictError as JSONParseError {
                var error = strictError
                do {
                    if ViewerDocument.mayHaveComments(data, error: error), let value = try parser.parseWithComments(data) {
                        self = .commentedJSON(value)
                        return
                    }
                } catch let commentedError as JSONParseError {
                    error = commentedError
                }
                let records = try NDJSONParser(parser: parser).parse(data, onProgress: onProgress)
                guard ViewerDocument.looksLikeLines(records)
                    || ViewerDocument.looksLikeLog(records)
                    || (format == .text && ViewerDocument.isProse(data)) else { throw error }
                self = .lines(records)
            }
        }
    }

    private static func mayHaveComments(_ data: Data, error: JSONParseError) -> Bool {
        let rest = data.dropFirst(error.offset).prefix(2)
        guard let first = rest.first else { return false }
        return first == Byte.rightBrace || first == Byte.rightBracket
            || rest.elementsEqual([Byte.slash, Byte.slash]) || rest.elementsEqual([Byte.slash, Byte.asterisk])
    }

    private static func looksLikeLines(_ records: [LogRecord]) -> Bool {
        let containers = records.filter { $0.value?.isContainer == true }.count
        return containers >= 2 && containers * 2 > records.count
    }

    private static func looksLikeLog(_ records: [LogRecord]) -> Bool {
        let sample = records.prefix(50)
        let marked = sample.filter { record in
            guard let first = record.rawText.first(where: { !$0.isWhitespace }), !"{}]\"".contains(first) else {
                return false
            }
            let line = PlainLogLine(record.rawText)
            return line.timestamp != nil || line.level != nil
        }
        return !marked.isEmpty && marked.count * 2 >= sample.count
    }

    private static func isProse(_ data: Data) -> Bool {
        let start = data.prefix(8_192)
        let first = start.first { ![Byte.space, Byte.tab, Byte.lineFeed, Byte.carriageReturn].contains($0) }
        guard let first, !start.contains(0) else { return false }
        return ![Byte.leftBrace, Byte.leftBracket, Byte.quote].contains(first)
    }
}

extension ViewerDocument {
    public func formatted(with formatter: JSONFormatter) -> String {
        switch self {
        case .json(let value), .commentedJSON(let value):
            return formatter.string(from: value)
        case .lines(let records):
            var log = FormattedLog(formatter: formatter)
            return log.replaceRecords(from: 1, with: records).text
        }
    }
}
