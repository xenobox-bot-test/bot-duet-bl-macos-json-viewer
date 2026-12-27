struct KotlinTypeWriter {
    private static let keywords: Set<String> = [
        "as", "break", "class", "continue", "do", "else", "false", "for", "fun", "if", "in", "interface", "is", "null",
        "object", "package", "return", "super", "this", "throw", "true", "try", "typealias", "typeof", "val", "var",
        "when", "while"
    ]
    private static let knownTypes: Set<String> = [
        "Any", "Array", "Boolean", "Double", "Int", "JsonElement", "List", "Long", "Map", "Pair", "SerialName",
        "Serializable", "Set", "String", "Unit"
    ]

    private var names = UsedNames(KotlinTypeWriter.knownTypes)
    private var declarations: [String] = []

    mutating func code(of shape: Shape, named name: String) -> String {
        let type = typeName(for: shape, named: name)
        if shape.objectCount == 0 || shape.kindCount > 1 {
            declarations.insert("typealias \(names.unique(name)) = \(type)", at: 0)
        }
        return declarations.joined(separator: "\n\n") + "\n"
    }

    private mutating func typeName(for shape: Shape, named name: String) -> String {
        plainTypeName(for: shape, named: name) + (shape.hasNull ? "?" : "")
    }

    private mutating func plainTypeName(for shape: Shape, named name: String) -> String {
        guard shape.kindCount == 1 else { return "JsonElement" }
        if shape.hasBool { return "Boolean" }
        if shape.hasFraction { return "Double" }
        if shape.hasInteger { return "Long" }
        if shape.hasString { return "String" }
        if let elements = shape.elements {
            return "List<\(typeName(for: elements, named: TypeName.element(of: name)))>"
        }
        return declare(shape, named: names.unique(name))
    }

    private mutating func declare(_ shape: Shape, named name: String) -> String {
        let position = declarations.count
        declarations.append("")
        var properties = UsedNames([])
        var lines: [String] = []
        for field in shape.fields {
            let property = properties.unique(TypeName.property(field.key))
            if property != field.key {
                lines.append("    @SerialName(\(JSONFormatter.quoted(field.key).replacing("$", with: "\\$")))")
            }
            let shown = Self.keywords.contains(property) ? "`\(property)`" : property
            var type = typeName(for: field.shape, named: TypeName.type(field.key))
            if shape.isMissingSometimes(field) { type += type.hasSuffix("?") ? " = null" : "? = null" }
            lines.append("    val \(shown): \(type),")
        }
        let body = lines.isEmpty ? ["class \(name)"] : ["data class \(name)("] + lines + [")"]
        declarations[position] = (["@Serializable"] + body).joined(separator: "\n")
        return name
    }
}
