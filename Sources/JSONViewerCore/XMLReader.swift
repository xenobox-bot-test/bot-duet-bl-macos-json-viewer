import Foundation

public struct XMLReader: Sendable {
    public static let attributePrefix = "@"
    public static let textKey = "#text"

    public init() {}

    public func parse(_ data: Data, onProgress: @escaping ParseProgressHandler = { _ in }) throws -> JSONValue {
        let builder = XMLTreeBuilder(checkCancellation: { try onProgress(0) })
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        let isParsed = parser.parse()
        if let interruption = builder.interruption { throw interruption }
        if isParsed, let root = builder.root { return root }
        let line = max(builder.errorLine ?? parser.lineNumber, 1)
        throw JSONParseError(
            reason: .invalidXML,
            offset: PropertyListReader.offset(ofLine: line, in: data),
            line: line,
            column: 1
        )
    }
}

private final class XMLTreeBuilder: NSObject, XMLParserDelegate {
    private struct Element {
        let name: String
        var keys: [String] = []
        var values: [String: [JSONValue]] = [:]
        var text = ""

        mutating func add(_ value: JSONValue, for key: String) {
            if values[key] == nil { keys.append(key) }
            values[key, default: []].append(value)
        }

        var value: JSONValue {
            let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keys.isEmpty else { return XMLTreeBuilder.value(of: content) }
            var members = keys.map { key -> JSONMember in
                let found = values[key] ?? []
                return JSONMember(key: key, value: found.count == 1 ? found[0] : .array(found))
            }
            if !content.isEmpty {
                members.append(JSONMember(key: XMLReader.textKey, value: XMLTreeBuilder.value(of: content)))
            }
            return .object(members)
        }
    }

    private static let errorLineKey = "NSXMLParserErrorLineNumber"
    private static let checkInterval = 4_096

    private(set) var root: JSONValue?
    private(set) var errorLine: Int?
    private(set) var interruption: Error?
    private let checkCancellation: () throws -> Void
    private var elements: [Element] = []
    private var elementCount = 0

    init(checkCancellation: @escaping () throws -> Void) {
        self.checkCancellation = checkCancellation
    }

    private static func value(of text: String) -> JSONValue {
        CSVField(text: text, isQuoted: false).value
    }

    func parser(
        _ parser: XMLParser,
        didStartElement name: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        elementCount += 1
        if elementCount % XMLTreeBuilder.checkInterval == 0 {
            do {
                try checkCancellation()
            } catch {
                interruption = error
                parser.abortParsing()
                return
            }
        }
        var element = Element(name: name)
        for (key, text) in attributes.sorted(by: { $0.key < $1.key }) {
            element.add(XMLTreeBuilder.value(of: text), for: XMLReader.attributePrefix + key)
        }
        elements.append(element)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard !elements.isEmpty else { return }
        elements[elements.count - 1].text += string
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        guard !elements.isEmpty else { return }
        elements[elements.count - 1].text += String(decoding: block, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let element = elements.popLast() else { return }
        if elements.isEmpty {
            root = .object([JSONMember(key: element.name, value: element.value)])
        } else {
            elements[elements.count - 1].add(element.value, for: element.name)
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred error: Error) {
        guard errorLine == nil else { return }
        errorLine = (error as NSError).userInfo[XMLTreeBuilder.errorLineKey] as? Int ?? parser.lineNumber
    }
}
