import Foundation

public struct TypeSketch: Sendable {
    public enum Language: String, CaseIterable, Sendable {
        case swift = "Swift"
        case typeScript = "TypeScript"
        case go = "Go"
        case kotlin = "Kotlin"
        case schema = "JSON Schema"
    }

    private let root: Shape
    private let name: String

    public init(of value: JSONValue, named name: String = "Root") {
        let shape = Shape()
        shape.add(value)
        root = shape
        self.name = TypeName.type(name)
    }

    public func code(in language: Language) -> String {
        switch language {
        case .swift:
            var writer = SwiftTypeWriter()
            return writer.code(of: root, named: name)
        case .typeScript:
            var writer = TypeScriptWriter()
            return writer.code(of: root, named: name)
        case .go:
            var writer = GoTypeWriter()
            return writer.code(of: root, named: name)
        case .kotlin:
            var writer = KotlinTypeWriter()
            return writer.code(of: root, named: name)
        case .schema:
            return root.schemaText
        }
    }
}

final class Shape: @unchecked Sendable {
    struct Field {
        let key: String
        let shape: Shape
    }

    private(set) var valueCount = 0
    private(set) var objectCount = 0
    private(set) var hasNull = false
    private(set) var hasBool = false
    private(set) var hasInteger = false
    private(set) var hasFraction = false
    private(set) var hasString = false
    private(set) var elements: Shape?
    private(set) var fields: [Field] = []
    private var positions: [String: Int] = [:]
    private var lastObjects: [Int] = []

    func add(_ value: JSONValue) {
        valueCount += 1
        switch value {
        case .null:
            hasNull = true
        case .bool:
            hasBool = true
        case .number(let number):
            if Int(number.literal) == nil {
                hasFraction = true
            } else {
                hasInteger = true
            }
        case .string:
            hasString = true
        case .array(let values):
            let shape = elements ?? Shape()
            elements = shape
            for value in values { shape.add(value) }
        case .object(let members):
            objectCount += 1
            for member in members {
                let position = position(of: member.key)
                guard lastObjects[position] != objectCount else { continue }
                lastObjects[position] = objectCount
                fields[position].shape.add(member.value)
            }
        }
    }

    private func position(of key: String) -> Int {
        if let position = positions[key] { return position }
        let position = fields.count
        positions[key] = position
        fields.append(Field(key: key, shape: Shape()))
        lastObjects.append(0)
        return position
    }

    func isMissingSometimes(_ field: Field) -> Bool {
        field.shape.valueCount < objectCount
    }

    var kindCount: Int {
        [hasBool, hasInteger || hasFraction, hasString, elements != nil, objectCount > 0].filter { $0 }.count
    }
}

enum TypeName {
    static func type(_ key: String) -> String {
        let words = words(in: key)
        let name = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        guard let first = name.first else { return "Value" }
        return first.isLetter ? name : "Type" + name
    }

    static func property(_ key: String) -> String {
        let words = words(in: key)
        guard let start = words.first else { return "value" }
        let first = start.allSatisfy(\.isUppercase) ? start.lowercased() : start.prefix(1).lowercased() + start.dropFirst()
        let name = first + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        return name.first?.isLetter == true ? name : "value" + name
    }

    static func element(of name: String) -> String {
        let singular = singular(name)
        return singular == name ? name + "Item" : singular
    }

    private static func singular(_ name: String) -> String {
        if name.hasSuffix("ies"), name.count > 4 { return String(name.dropLast(3)) + "y" }
        if name.hasSuffix("ss") || !name.hasSuffix("s") || name.count < 3 { return name }
        return String(name.dropLast())
    }

    static func isIdentifier(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, !("0"..."9").contains(first) else { return false }
        return text.unicodeScalars.allSatisfy { $0 == "_" || ($0.isASCII && CharacterSet.alphanumerics.contains($0)) }
    }

    private static func words(in key: String) -> [String] {
        key.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

struct UsedNames {
    private var names: Set<String>

    init(_ names: Set<String>) {
        self.names = names
    }

    mutating func unique(_ name: String) -> String {
        var candidate = name
        var number = 2
        while !names.insert(candidate).inserted {
            candidate = "\(name)\(number)"
            number += 1
        }
        return candidate
    }
}
