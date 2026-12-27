import Foundation

public struct PropertyListReader: Sendable {
    private static let binaryMark = Data("bplist".utf8)

    public init() {}

    public static func isBinary(_ data: Data) -> Bool {
        data.starts(with: binaryMark)
    }

    public static func xml(from data: Data) throws -> Data {
        do {
            let content = try PropertyListSerialization.propertyList(from: data, format: nil)
            return try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0)
        } catch {
            throw JSONParseError(reason: .invalidPropertyList, offset: 0, line: 1, column: 1)
        }
    }

    public func parse(_ data: Data) throws -> JSONValue {
        let isXML = data.first { !$0.isBlankOrMark } == Byte.less
        let source = isXML ? data : try PropertyListReader.xml(from: data)
        let builder = PropertyListBuilder()
        let parser = XMLParser(data: source)
        parser.delegate = builder
        if parser.parse(), !builder.hasFailed, let value = builder.root { return value }
        let line = max(builder.failedLine ?? builder.errorLine ?? parser.lineNumber, 1)
        throw JSONParseError(
            reason: .invalidPropertyList,
            offset: PropertyListReader.offset(ofLine: line, in: source),
            line: line,
            column: 1
        )
    }

    private static func offset(ofLine line: Int, in data: Data) -> Int {
        var remaining = line - 1
        guard remaining > 0 else { return 0 }
        for (offset, byte) in data.enumerated() where byte == Byte.lineFeed {
            remaining -= 1
            if remaining == 0 { return offset + 1 }
        }
        return data.count
    }
}

private extension UInt8 {
    var isBlankOrMark: Bool {
        self <= Byte.space || [0xEF, 0xBB, 0xBF].contains(self)
    }
}

private final class PropertyListBuilder: NSObject, XMLParserDelegate {
    private enum Container {
        case list([JSONValue])
        case dictionary([JSONMember], key: String?)
    }

    private static let errorLineKey = "NSXMLParserErrorLineNumber"

    private(set) var root: JSONValue?
    private(set) var failedLine: Int?
    private(set) var errorLine: Int?
    private var containers: [Container] = []
    private var text = ""

    var hasFailed: Bool {
        failedLine != nil
    }

    func parser(
        _ parser: XMLParser,
        didStartElement name: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        text = ""
        switch name {
        case "dict":
            containers.append(.dictionary([], key: nil))
        case "array":
            containers.append(.list([]))
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred error: Error) {
        guard errorLine == nil else { return }
        errorLine = (error as NSError).userInfo[PropertyListBuilder.errorLineKey] as? Int ?? parser.lineNumber
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        text += String(decoding: block, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard !hasFailed else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isAccepted: Bool
        switch name {
        case "plist":
            isAccepted = true
        case "key":
            isAccepted = setKey(text)
        case "dict", "array":
            isAccepted = closeContainer()
        case "string":
            isAccepted = add(.string(text))
        case "integer", "real":
            isAccepted = add(YAMLScalar.value(of: trimmed, tag: nil))
        case "true", "false":
            isAccepted = add(.bool(name == "true"))
        case "date":
            isAccepted = add(.string(trimmed))
        case "data":
            isAccepted = add(.string(trimmed.filter { !$0.isWhitespace }))
        default:
            isAccepted = false
        }
        text = ""
        if !isAccepted {
            failedLine = parser.lineNumber
            parser.abortParsing()
        }
    }

    private func setKey(_ key: String) -> Bool {
        guard case .dictionary(let members, key: nil)? = containers.last else { return false }
        containers[containers.count - 1] = .dictionary(members, key: key)
        return true
    }

    private func closeContainer() -> Bool {
        switch containers.popLast() {
        case .list(let elements)?:
            return add(.array(elements))
        case .dictionary(let members, key: nil)?:
            return add(.object(members))
        case .dictionary?, nil:
            return false
        }
    }

    private func add(_ value: JSONValue) -> Bool {
        switch containers.popLast() {
        case .list(var elements)?:
            elements.append(value)
            containers.append(.list(elements))
        case .dictionary(var members, key: let key?)?:
            members.append(JSONMember(key: key, value: value))
            containers.append(.dictionary(members, key: nil))
        case .dictionary?:
            return false
        case nil:
            guard root == nil else { return false }
            root = value
        }
        return true
    }
}
