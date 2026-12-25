struct SwiftTypeWriter {
    private static let keywords: Set<String> = [
        "as", "associatedtype", "break", "case", "catch", "class", "continue", "default", "defer", "deinit", "do",
        "else", "enum", "extension", "fallthrough", "false", "fileprivate", "for", "func", "guard", "if", "import",
        "in", "init", "inout", "internal", "is", "let", "nil", "operator", "private", "protocol", "public", "repeat",
        "rethrows", "return", "self", "static", "struct", "subscript", "super", "switch", "throw", "throws", "true",
        "try", "typealias", "var", "where", "while"
    ]
    private static let knownTypes: Set<String> = [
        "Any", "Array", "Bool", "Codable", "CodingKeys", "Data", "Date", "Decodable", "Dictionary", "Double", "Encodable",
        "Error", "Int", "JSONValue", "Optional", "Result", "Self", "Set", "String", "Type", "URL"
    ]
    static let anyValue = """
    enum JSONValue: Codable {
        case null
        case bool(Bool)
        case number(Double)
        case string(String)
        case array([JSONValue])
        case object([String: JSONValue])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([JSONValue].self) {
                self = .array(value)
            } else {
                self = .object(try container.decode([String: JSONValue].self))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .null: try container.encodeNil()
            case .bool(let value): try container.encode(value)
            case .number(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .array(let value): try container.encode(value)
            case .object(let value): try container.encode(value)
            }
        }
    }
    """

    private var names = UsedNames(SwiftTypeWriter.knownTypes)
    private var declarations: [String] = []
    private var usesAnyValue = false

    mutating func code(of shape: Shape, named name: String) -> String {
        let type = typeName(for: shape, named: name)
        if shape.objectCount == 0 || shape.kindCount > 1 || shape.hasNull {
            declarations.insert("typealias \(names.unique(name)) = \(type)", at: 0)
        }
        if usesAnyValue { declarations.append(Self.anyValue) }
        return declarations.joined(separator: "\n\n") + "\n"
    }

    private mutating func typeName(for shape: Shape, named name: String) -> String {
        let type = plainTypeName(for: shape, named: name)
        return shape.hasNull && shape.kindCount == 1 ? type + "?" : type
    }

    private mutating func plainTypeName(for shape: Shape, named name: String) -> String {
        guard shape.kindCount == 1 else {
            usesAnyValue = true
            return "JSONValue"
        }
        if shape.hasBool { return "Bool" }
        if shape.hasFraction { return "Double" }
        if shape.hasInteger { return "Int" }
        if shape.hasString { return "String" }
        if let elements = shape.elements {
            return "[\(typeName(for: elements, named: TypeName.element(of: name)))]"
        }
        return declare(shape, named: names.unique(name))
    }

    private mutating func declare(_ shape: Shape, named name: String) -> String {
        let position = declarations.count
        declarations.append("")
        var properties = UsedNames([])
        var lines: [String] = []
        var keys: [String] = []
        var hasRenamedKey = false
        for field in shape.fields {
            let property = properties.unique(TypeName.property(field.key))
            let shown = Self.keywords.contains(property) ? "`\(property)`" : property
            var type = typeName(for: field.shape, named: TypeName.type(field.key))
            if shape.isMissingSometimes(field), !type.hasSuffix("?") { type += "?" }
            lines.append("    let \(shown): \(type)")
            hasRenamedKey = hasRenamedKey || property != field.key
            let isSame = property == field.key
            keys.append("        case \(shown)" + (isSame ? "" : " = \(JSONFormatter.quoted(field.key))"))
        }
        if hasRenamedKey {
            lines += ["", "    enum CodingKeys: String, CodingKey {"] + keys + ["    }"]
        }
        declarations[position] = (["struct \(name): Codable {"] + lines + ["}"]).joined(separator: "\n")
        return name
    }
}

struct TypeScriptWriter {
    private static let knownTypes: Set<String> = [
        "Array", "Boolean", "Date", "Error", "Function", "Map", "Number", "Object", "Promise", "Record", "Set",
        "String", "Symbol"
    ]

    private var names = UsedNames(TypeScriptWriter.knownTypes)
    private var declarations: [String] = []

    mutating func code(of shape: Shape, named name: String) -> String {
        let type = typeName(for: shape, named: name)
        if type != name {
            declarations.insert("export type \(names.unique(name)) = \(type);", at: 0)
        }
        return declarations.joined(separator: "\n\n") + "\n"
    }

    private mutating func typeName(for shape: Shape, named name: String) -> String {
        var types: [String] = []
        if shape.objectCount > 0 { types.append(declare(shape, named: names.unique(name))) }
        if let elements = shape.elements {
            let element = typeName(for: elements, named: TypeName.element(of: name))
            types.append(element.contains(" | ") ? "(\(element))[]" : element + "[]")
        }
        if shape.hasString { types.append("string") }
        if shape.hasInteger || shape.hasFraction { types.append("number") }
        if shape.hasBool { types.append("boolean") }
        if shape.hasNull { types.append("null") }
        return types.isEmpty ? "unknown" : types.joined(separator: " | ")
    }

    private mutating func declare(_ shape: Shape, named name: String) -> String {
        let position = declarations.count
        declarations.append("")
        let lines = shape.fields.map { field in
            let key = TypeName.isIdentifier(field.key) ? field.key : JSONFormatter.quoted(field.key)
            let mark = shape.isMissingSometimes(field) ? "?" : ""
            return "  \(key)\(mark): \(typeName(for: field.shape, named: TypeName.type(field.key)));"
        }
        declarations[position] = (["export interface \(name) {"] + lines + ["}"]).joined(separator: "\n")
        return name
    }
}
