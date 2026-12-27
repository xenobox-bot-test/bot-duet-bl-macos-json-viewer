public struct YAMLFormatter: Sendable {
    private static let indentation = "  "
    private static let reserved: Set<String> = ["true", "false", "null", "yes", "no", "on", "off", "y", "n"]
    private static let plainPunctuation: Set<Unicode.Scalar> = ["_", ".", "/", "@", "-", " ", "(", ")", "+", "="]
    private static let lineSeparators: Set<Unicode.Scalar> = ["\u{2028}", "\u{2029}", "\u{FEFF}"]

    private let sortsKeys: Bool

    public init(sortsKeys: Bool = false) {
        self.sortsKeys = sortsKeys
    }

    public func string(from value: JSONValue) -> String {
        var text = ""
        write(value, at: 0, into: &text)
        return text + "\n"
    }

    private func write(_ value: JSONValue, at depth: Int, into text: inout String) {
        switch value {
        case .object(let members) where !members.isEmpty:
            let ordered = sortsKeys ? members.sorted { $0.key < $1.key } : members
            for (index, member) in ordered.enumerated() {
                if index > 0 { startLine(at: depth, in: &text) }
                text += "\(YAMLFormatter.word(member.key)):"
                if member.value.isContainer, member.value.childCount > 0 {
                    startLine(at: depth + 1, in: &text)
                } else {
                    text += " "
                }
                write(member.value, at: depth + 1, into: &text)
            }
        case .array(let elements) where !elements.isEmpty:
            for (index, element) in elements.enumerated() {
                if index > 0 { startLine(at: depth, in: &text) }
                text += "- "
                write(element, at: depth + 1, into: &text)
            }
        case .object:
            text += "{}"
        case .array:
            text += "[]"
        case .string(let content):
            write(content, at: depth, into: &text)
        case .null, .bool, .number:
            text += value.scalarText ?? ""
        }
    }

    private func write(_ content: String, at depth: Int, into text: inout String) {
        guard depth > 0, YAMLFormatter.canBeBlock(content) else {
            text += YAMLFormatter.word(content)
            return
        }
        text += content.hasSuffix("\n") ? "|" : "|-"
        let lines = content.hasSuffix("\n") ? content.dropLast() : content[...]
        for line in lines.split(separator: "\n", omittingEmptySubsequences: false) {
            guard !line.isEmpty else {
                text += "\n"
                continue
            }
            startLine(at: depth, in: &text)
            text += line
        }
    }

    private func startLine(at depth: Int, in text: inout String) {
        text += "\n" + String(repeating: YAMLFormatter.indentation, count: depth)
    }

    private static func canBeBlock(_ content: String) -> Bool {
        guard let first = content.first, first != " ", first != "\t", first != "\n",
              content.dropLast().contains("\n"), !content.hasSuffix("\n\n") else { return false }
        return content.unicodeScalars.allSatisfy { scalar in
            scalar == "\n" || scalar == "\t" || (scalar.value >= 0x20 && !needsEscape(scalar))
        }
    }

    private static func word(_ content: String) -> String {
        guard !isPlain(content) else { return content }
        let quoted = JSONFormatter.quoted(content)
        guard quoted.unicodeScalars.contains(where: needsEscape) else { return quoted }
        return quoted.unicodeScalars.reduce(into: "") { text, scalar in
            if needsEscape(scalar) {
                text += "\\u\(String(0x10000 + scalar.value, radix: 16).dropFirst())"
            } else {
                text.unicodeScalars.append(scalar)
            }
        }
    }

    private static func needsEscape(_ scalar: Unicode.Scalar) -> Bool {
        (0x7F...0x9F).contains(scalar.value) || lineSeparators.contains(scalar)
    }

    private static func isPlain(_ content: String) -> Bool {
        guard let first = content.unicodeScalars.first, first.properties.isAlphabetic || first == "_" || first == "/",
              content.last != " ", !reserved.contains(content.lowercased()) else { return false }
        return content.unicodeScalars.allSatisfy {
            $0.properties.isAlphabetic || $0.properties.numericType != nil || plainPunctuation.contains($0)
        }
    }
}
