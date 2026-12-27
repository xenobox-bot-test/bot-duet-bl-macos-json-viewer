import Foundation

public struct JSONFormatter: Hashable, Sendable {
    public enum Style: Hashable, Sendable {
        case compact
        case pretty(indent: String)
        case yaml
    }

    public var style: Style
    public var sortsKeys: Bool

    public init(style: Style = .pretty(indent: "  "), sortsKeys: Bool = false) {
        self.style = style
        self.sortsKeys = sortsKeys
    }

    public func string(from value: JSONValue) -> String {
        if style == .yaml { return YAMLFormatter(sortsKeys: sortsKeys).string(from: value) }
        var writer = JSONWriter(style: style, sortsKeys: sortsKeys)
        writer.write(value, depth: 0)
        return String(decoding: writer.output, as: UTF8.self)
    }

    public static func quoted(_ text: String) -> String {
        var writer = JSONWriter(style: .compact, sortsKeys: false)
        writer.write(text)
        return String(decoding: writer.output, as: UTF8.self)
    }
}

struct JSONWriter {
    private(set) var output: [UInt8] = []
    private let indent: [UInt8]?
    private let sortsKeys: Bool

    init(style: JSONFormatter.Style, sortsKeys: Bool) {
        switch style {
        case .compact, .yaml:
            indent = nil
        case .pretty(let text):
            indent = Array(text.utf8)
        }
        self.sortsKeys = sortsKeys
    }

    mutating func write(_ value: JSONValue, depth: Int) {
        switch value {
        case .null:
            output.append(contentsOf: "null".utf8)
        case .bool(let flag):
            output.append(contentsOf: (flag ? "true" : "false").utf8)
        case .number(let number):
            output.append(contentsOf: number.literal.utf8)
        case .string(let text):
            write(text)
        case .array(let elements):
            writeContainer(open: Byte.leftBracket, close: Byte.rightBracket, count: elements.count, depth: depth) { writer, index in
                writer.write(elements[index], depth: depth + 1)
            }
        case .object(let members):
            let ordered = sortsKeys ? members.sorted { $0.key < $1.key } : members
            writeContainer(open: Byte.leftBrace, close: Byte.rightBrace, count: ordered.count, depth: depth) { writer, index in
                writer.write(ordered[index].key)
                writer.output.append(Byte.colon)
                if writer.indent != nil { writer.output.append(Byte.space) }
                writer.write(ordered[index].value, depth: depth + 1)
            }
        }
    }

    mutating func write(_ text: String) {
        output.append(Byte.quote)
        for byte in text.utf8 {
            switch byte {
            case Byte.quote, Byte.backslash:
                output.append(Byte.backslash)
                output.append(byte)
            case Byte.lineFeed:
                output.append(contentsOf: "\\n".utf8)
            case Byte.carriageReturn:
                output.append(contentsOf: "\\r".utf8)
            case Byte.tab:
                output.append(contentsOf: "\\t".utf8)
            case 0x08:
                output.append(contentsOf: "\\b".utf8)
            case 0x0C:
                output.append(contentsOf: "\\f".utf8)
            case 0..<Byte.space:
                output.append(contentsOf: "\\u00".utf8)
                output.append(hexDigit(byte >> 4))
                output.append(hexDigit(byte & 0x0F))
            default:
                output.append(byte)
            }
        }
        output.append(Byte.quote)
    }

    private mutating func writeContainer(
        open: UInt8,
        close: UInt8,
        count: Int,
        depth: Int,
        element: (inout JSONWriter, Int) -> Void
    ) {
        output.append(open)
        for index in 0..<count {
            if index > 0 { output.append(Byte.comma) }
            breakLine(depth: depth + 1)
            element(&self, index)
        }
        if count > 0 { breakLine(depth: depth) }
        output.append(close)
    }

    private mutating func breakLine(depth: Int) {
        guard let indent else { return }
        output.append(Byte.lineFeed)
        for _ in 0..<depth {
            output.append(contentsOf: indent)
        }
    }

    private func hexDigit(_ value: UInt8) -> UInt8 {
        value < 10 ? Byte.zero + value : UInt8(ascii: "a") + value - 10
    }
}
