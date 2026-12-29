import Foundation

public struct SettingsParser: Sendable {
    private static let commentMarks: Set<Character> = ["#", ";", "!"]
    private static let quotes: Set<Character> = ["\"", "'"]
    private static let codeLength = 4

    public init() {}

    public func parse(_ data: Data) -> JSONValue {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return parse(text)
    }

    public func parse(_ text: String) -> JSONValue {
        var top: [JSONMember] = []
        var names: [String] = []
        var sections: [String: [JSONMember]] = [:]
        var current: String?
        for line in SettingsParser.lines(of: text) {
            if let name = SettingsParser.sectionName(line) {
                if sections[name] == nil {
                    names.append(name)
                    sections[name] = []
                }
                current = name
            } else if let member = SettingsParser.member(line) {
                if let current {
                    sections[current]?.append(member)
                } else {
                    top.append(member)
                }
            }
        }
        return .object(top + names.map { JSONMember(key: $0, value: .object(sections[$0] ?? [])) })
    }

    private static func lines(of text: String) -> [String] {
        var lines: [String] = []
        var continues = false
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let content = line.trimmingCharacters(in: .whitespaces)
            let isIndented = line.first?.isWhitespace == true
            if continues, isIndented, !content.isEmpty, let last = lines.popLast() {
                lines.append(String(last.dropLast()) + content)
            } else if let first = content.first, !commentMarks.contains(first) {
                lines.append(content)
            } else {
                continues = false
                continue
            }
            continues = content.reversed().prefix(while: { $0 == "\\" }).count % 2 == 1
        }
        return lines
    }

    private static func sectionName(_ line: String) -> String? {
        guard line.first == "[", let end = line.lastIndex(of: "]") else { return nil }
        let rest = line[line.index(after: end)...].trimmingCharacters(in: .whitespaces)
        guard rest.isEmpty || rest.first.map(commentMarks.contains) == true else { return nil }
        return line[line.index(after: line.startIndex)..<end].trimmingCharacters(in: .whitespaces)
    }

    private static func member(_ line: String) -> JSONMember? {
        let content = line.hasPrefix("export ") ? line.dropFirst("export ".count) : line[...]
        guard let separator = separatorIndex(in: content) else {
            return JSONMember(key: String(content), value: .null)
        }
        let key = content[..<separator].trimmingCharacters(in: .whitespaces)
        let value = content[content.index(after: separator)...].trimmingCharacters(in: .whitespaces)
        return JSONMember(key: decoded(key), value: .string(decoded(unquoted(value))))
    }

    private static func separatorIndex(in line: Substring) -> Substring.Index? {
        guard let equals = line.firstIndex(of: "=") else { return line.firstIndex(of: ":") }
        guard let colon = line[..<equals].firstIndex(of: ":") else { return equals }
        return line[line.index(after: colon)].isWhitespace ? colon : equals
    }

    private static func unquoted(_ value: String) -> String {
        guard let quote = value.first, quotes.contains(quote),
              let end = value.dropFirst().firstIndex(of: quote) else { return value }
        let rest = value[value.index(after: end)...].trimmingCharacters(in: .whitespaces)
        guard rest.isEmpty || rest.first.map(commentMarks.contains) == true else { return value }
        return String(value[value.index(after: value.startIndex)..<end])
    }

    private static func decoded(_ text: String) -> String {
        guard text.contains("\\u") else { return text }
        var units: [UInt16] = []
        var rest = text[...]
        while let first = rest.first {
            let digits = rest.dropFirst(2).prefix(codeLength)
            if rest.hasPrefix("\\u"), digits.count == codeLength, let unit = UInt16(digits, radix: 16) {
                units.append(unit)
                rest = rest.dropFirst(2 + codeLength)
            } else {
                units.append(contentsOf: String(first).utf16)
                rest = rest.dropFirst()
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}
